data "aws_caller_identity" "current" {}
data "aws_region" "current" {}
data "aws_partition" "current" {}
data "aws_elb_service_account" "current" {}

locals {
  account        = data.aws_caller_identity.current.account_id
  region         = data.aws_region.current.region
  container_name = "server"

  # Every file the init container writes: the CA bundle plus `files`, in a
  # fixed order so the task definition does not change between plans.
  init_files = merge(
    { for path, f in var.files : path => {
      value_from = (f.json_key == null && f.version_id == null
        ? f.secret_arn
      : format("%s:%s::%s", f.secret_arn, f.json_key == null ? "" : f.json_key, f.version_id == null ? "" : f.version_id))
      secret_arn = f.secret_arn
    } },
    var.ca_bundle == null ? {} : { (var.ca_bundle.path) = {
      value_from = var.ca_bundle.version_id == null ? var.ca_bundle.secret_arn : format("%s:::%s", var.ca_bundle.secret_arn, var.ca_bundle.version_id)
      secret_arn = var.ca_bundle.secret_arn
    } },
  )
  init_paths = sort(keys(local.init_files))
  # One task volume per directory, mounted writable in the init container and
  # read-only in the server.
  init_dirs  = sort(distinct([for p in local.init_paths : dirname(p)]))
  has_init   = length(local.init_paths) > 0
  init_mount = { for i, d in local.init_dirs : d => "init-files-${i}" }

  # Fargate's valid memory sizes (MiB) for each CPU size.
  fargate_memory = {
    256  = [512, 1024, 2048]
    512  = [for gb in range(1, 5) : gb * 1024]
    1024 = [for gb in range(2, 9) : gb * 1024]
    2048 = [for gb in range(4, 17) : gb * 1024]
    4096 = [for gb in range(8, 31) : gb * 1024]
  }

  # arn[:json-key:version-stage:version-id]; the bare ARN when nothing is selected.
  secret_value_from = {
    for name, s in var.secrets : name => (
      s.json_key == null && s.version_id == null
      ? s.arn
      : format("%s:%s::%s", s.arn, s.json_key == null ? "" : s.json_key, s.version_id == null ? "" : s.version_id)
    )
  }
  # Execution-role read access needs the secret ARNs without the selector suffix.
  secret_arns = distinct(concat(
    [for s in var.secrets : s.arn],
    [for f in values(local.init_files) : f.secret_arn],
  ))
  # From which inputs are set, not from the ARNs: those are unknown until the
  # secrets exist, and a count must be known at plan time.
  reads_secrets = length(var.secrets) > 0 || length(var.files) > 0 || var.ca_bundle != null

  metrics_group = "/ecs/${var.name}/metrics"
  # Passed as AOT_CONFIG_CONTENT, so no config file or custom image.
  metrics_config = var.metrics_sidecar == null ? null : yamlencode({
    extensions = { health_check = {} }
    receivers = {
      prometheus = {
        # Pinned off: with suffix trimming, counters lose `_total` and no
        # declaration matches them.
        trim_metric_suffixes = false
        config = {
          scrape_configs = [{
            job_name        = var.name
            scrape_interval = "${var.metrics_sidecar.scrape_seconds}s"
            metrics_path    = var.metrics_sidecar.path
            static_configs  = [{ targets = ["127.0.0.1:${var.metrics_sidecar.port}"] }]
          }]
        }
      }
    }
    processors = merge(
      {
        # Fills {TaskId}, so each task writes its own stream.
        resourcedetection = { detectors = ["ecs"], timeout = "5s" }
        batch             = {}
      },
      length(var.metrics_sidecar.histogram_metrics) == 0 ? {} : {
        cumulativetodelta = { include = { match_type = "strict", metrics = var.metrics_sidecar.histogram_metrics } }
      },
    )
    exporters = {
      awsemf = {
        namespace               = var.metrics_sidecar.namespace
        log_group_name          = local.metrics_group
        log_stream_name         = "emf/{TaskId}"
        dimension_rollup_option = "NoDimensionRollup"
        # Without it the first value of a new counter series is dropped, and
        # rare-event counters appear first exactly when the event happens.
        retain_initial_value_of_delta_metric = true
        metric_declarations                  = var.metrics_sidecar.metric_declarations
      }
    }
    service = {
      extensions = ["health_check"]
      pipelines = {
        metrics = {
          receivers  = ["prometheus"]
          processors = concat(["resourcedetection"], length(var.metrics_sidecar.histogram_metrics) == 0 ? [] : ["cumulativetodelta"], ["batch"])
          exporters  = ["awsemf"]
        }
      }
    }
  })

  common_log_options = {
    "awslogs-group"   = aws_cloudwatch_log_group.server.name
    "awslogs-region"  = local.region
    "mode"            = "non-blocking"
    "max-buffer-size" = "8m"
  }
}

# --- logs ----------------------------------------------------------------

resource "aws_cloudwatch_log_group" "server" {
  name              = "/ecs/${var.name}"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
  tags              = var.tags
}

# --- IAM -------------------------------------------------------------------

data "aws_iam_policy_document" "ecs_tasks_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${data.aws_partition.current.partition}:ecs:${local.region}:${local.account}:*"]
    }
  }
}

# Used by ECS to start the task: pull the image, write logs, read the secrets.
resource "aws_iam_role" "execution" {
  name               = "${var.name}-ecs-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "execution_managed" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "execution_secrets" {
  count = local.reads_secrets ? 1 : 0

  statement {
    sid       = "ReadTheTaskSecrets"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = local.secret_arns
  }

  statement {
    sid       = "DecryptThroughSecretsManager"
    actions   = ["kms:Decrypt"]
    resources = [var.kms_key_arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["secretsmanager.${local.region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "execution_secrets" {
  count  = local.reads_secrets ? 1 : 0
  name   = "read-task-secrets"
  role   = aws_iam_role.execution.id
  policy = data.aws_iam_policy_document.execution_secrets[0].json
}

# Assumed by the server process. No permissions unless the product asks.
resource "aws_iam_role" "task" {
  name               = "${var.name}-ecs-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
  tags               = var.tags
}

resource "aws_cloudwatch_log_group" "metrics" {
  count             = var.metrics_sidecar == null ? 0 : 1
  name              = local.metrics_group
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
  tags              = var.tags
}

# The collector writes EMF events to its own group only; no CreateLogGroup,
# so Terraform stays the owner of the group and its retention.
data "aws_iam_policy_document" "task_metrics" {
  count = var.metrics_sidecar == null ? 0 : 1
  statement {
    actions   = ["logs:CreateLogStream", "logs:DescribeLogStreams", "logs:PutLogEvents"]
    resources = [aws_cloudwatch_log_group.metrics[0].arn, "${aws_cloudwatch_log_group.metrics[0].arn}:*"]
  }
}

resource "aws_iam_role_policy" "task_metrics" {
  count  = var.metrics_sidecar == null ? 0 : 1
  name   = "publish-metrics"
  role   = aws_iam_role.task.id
  policy = data.aws_iam_policy_document.task_metrics[0].json
}

resource "aws_iam_role_policy" "task_extra" {
  # Keyed by name, not by the document: a document built from resources created
  # in the same apply is unknown at plan time, and for_each keys must be known.
  for_each = var.task_role_policies
  name     = each.key
  role     = aws_iam_role.task.id
  policy   = each.value
}

data "aws_iam_policy_document" "task_exec" {
  count = var.enable_execute_command ? 1 : 0
  statement {
    actions = [
      "ssmmessages:CreateControlChannel",
      "ssmmessages:CreateDataChannel",
      "ssmmessages:OpenControlChannel",
      "ssmmessages:OpenDataChannel",
    ]
    resources = ["*"]
  }
  statement {
    actions   = ["logs:DescribeLogGroups"]
    resources = ["*"]
  }
  statement {
    actions   = ["logs:CreateLogStream", "logs:DescribeLogStreams", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.exec[0].arn}:*"]
  }
  statement {
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_role_policy" "task_exec" {
  count  = var.enable_execute_command ? 1 : 0
  name   = "ecs-exec"
  role   = aws_iam_role.task.id
  policy = data.aws_iam_policy_document.task_exec[0].json
}

# --- cluster -------------------------------------------------------------

resource "aws_cloudwatch_log_group" "exec" {
  count             = var.enable_execute_command ? 1 : 0
  name              = "/ecs/${var.name}/exec"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
  tags              = var.tags
}

resource "aws_ecs_cluster" "this" {
  name = var.name
  tags = var.tags

  setting {
    name  = "containerInsights"
    value = "enhanced"
  }

  configuration {
    execute_command_configuration {
      kms_key_id = var.kms_key_arn
      logging    = var.enable_execute_command ? "OVERRIDE" : "DEFAULT"

      dynamic "log_configuration" {
        for_each = var.enable_execute_command ? [1] : []
        content {
          cloud_watch_encryption_enabled = true
          cloud_watch_log_group_name     = aws_cloudwatch_log_group.exec[0].name
        }
      }
    }
  }
}

# --- task definition -------------------------------------------------------

resource "aws_ecs_task_definition" "this" {
  family                   = var.name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.cpu
  memory                   = var.memory
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.task.arn
  tags                     = var.tags

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = var.cpu_architecture
  }

  # The root filesystem is read-only; /tmp is the one writable path.
  volume {
    name = "tmp"
  }

  dynamic "volume" {
    for_each = local.init_mount
    content {
      name = volume.value
    }
  }

  container_definitions = jsonencode(concat(
    local.has_init ? [{
      name      = "files-init"
      image     = var.init_image
      essential = false
      # Root, because a fresh task volume is root-owned, but with every
      # capability dropped; the files it writes are world-readable, never
      # writable. Paths are validated to a safe character set, and values only
      # ever travel through the environment, never through the command line.
      user = "0"
      command = [
        "sh", "-c",
        join(" && ", concat(["set -e", "umask 0222"], [
          for i, p in local.init_paths : "printf '%s\\n' \"$FILE_${i}\" > '${p}'"
        ])),
      ]
      secrets                = [for i, p in local.init_paths : { name = "FILE_${i}", valueFrom = local.init_files[p].value_from }]
      readonlyRootFilesystem = true
      mountPoints            = [for d, v in local.init_mount : { sourceVolume = v, containerPath = d, readOnly = false }]
      linuxParameters        = { capabilities = { drop = ["ALL"] } }
      logConfiguration = {
        logDriver = "awslogs"
        options   = merge(local.common_log_options, { "awslogs-stream-prefix" = "files-init" })
      }
    }] : [],
    [{
      name                   = local.container_name
      image                  = var.image
      essential              = true
      user                   = var.container_user
      readonlyRootFilesystem = true
      stopTimeout            = var.stop_timeout_seconds
      portMappings           = [{ containerPort = var.container_port, protocol = "tcp" }]
      environment            = [for k in sort(keys(var.environment)) : { name = k, value = var.environment[k] }]
      secrets                = [for k in sort(keys(local.secret_value_from)) : { name = k, valueFrom = local.secret_value_from[k] }]
      linuxParameters = {
        initProcessEnabled = true
        capabilities       = { drop = ["ALL"] }
      }
      mountPoints = concat(
        [{ sourceVolume = "tmp", containerPath = "/tmp", readOnly = false }],
        [for d, v in local.init_mount : { sourceVolume = v, containerPath = d, readOnly = true }],
      )
      dependsOn = local.has_init ? [{ containerName = "files-init", condition = "SUCCESS" }] : []
      ulimits   = [{ name = "nofile", softLimit = 65536, hardLimit = 65536 }]
      logConfiguration = {
        logDriver = "awslogs"
        options   = merge(local.common_log_options, { "awslogs-stream-prefix" = "server" })
      }
    }],
    var.metrics_sidecar == null ? [] : [{
      name  = "metrics"
      image = var.metrics_sidecar.image
      # Not essential: a dead collector must not stop the server.
      # modules/alerting's metrics-missing alarm counts heartbeat samples
      # against running tasks, so one task's dead collector shows.
      essential              = false
      memoryReservation      = 64
      memory                 = 256
      readonlyRootFilesystem = true
      environment = [
        { name = "AOT_CONFIG_CONTENT", value = local.metrics_config },
        { name = "AWS_REGION", value = local.region },
      ]
      # Read-only with no writable mount: the collector keeps nothing on disk.
      linuxParameters = { capabilities = { drop = ["ALL"] } }
      healthCheck = {
        command     = ["CMD", "/healthcheck"]
        interval    = 30
        timeout     = 5
        retries     = 3
        startPeriod = 10
      }
      logConfiguration = {
        logDriver = "awslogs"
        options   = merge(local.common_log_options, { "awslogs-stream-prefix" = "metrics" })
      }
    }],
  ))

  lifecycle {
    precondition {
      condition     = contains(local.fargate_memory[var.cpu], var.memory)
      error_message = "memory ${var.memory} is not valid on Fargate for cpu ${var.cpu}; valid: ${join(", ", [for m in local.fargate_memory[var.cpu] : tostring(m)])}."
    }
    precondition {
      condition     = var.stop_timeout_seconds > var.deregistration_delay_seconds
      error_message = "stop_timeout_seconds must exceed deregistration_delay_seconds, or ECS kills tasks the load balancer is still draining."
    }
    precondition {
      condition     = var.metrics_sidecar == null || try(var.metrics_sidecar.port, 0) != var.container_port
      error_message = "The metrics port must differ from the container port: the load balancer must never reach the metrics endpoint."
    }
    precondition {
      condition     = var.ca_bundle == null || !contains(keys(var.files), try(var.ca_bundle.path, ""))
      error_message = "ca_bundle.path is also listed in files."
    }
    precondition {
      condition = alltrue([for a in local.init_dirs : alltrue([
        for b in local.init_dirs : a == b || !startswith("${b}/", "${a}/")
      ])])
      error_message = "File directories must not nest (one volume per directory): ${join(", ", local.init_dirs)}."
    }
    precondition {
      condition     = length(setintersection(toset(keys(var.environment)), toset(keys(var.secrets)))) == 0
      error_message = "A variable is set both in environment and in secrets."
    }
  }
}

# --- security groups -------------------------------------------------------

resource "aws_security_group" "alb" {
  name        = "${var.name}-alb"
  description = "${var.name} load balancer"
  vpc_id      = var.vpc_id
  tags        = var.tags
}

resource "aws_vpc_security_group_ingress_rule" "alb_cidr" {
  for_each = { for pair in setproduct(var.ingress_cidrs, [80, 443]) : "${pair[0]}-${pair[1]}" => pair }

  security_group_id = aws_security_group.alb.id
  description       = each.value[1] == 80 ? "HTTP, redirected to HTTPS" : "HTTPS"
  ip_protocol       = "tcp"
  from_port         = each.value[1]
  to_port           = each.value[1]
  cidr_ipv4         = each.value[0]
}

resource "aws_vpc_security_group_ingress_rule" "alb_prefix_list" {
  for_each = { for pair in setproduct(var.ingress_prefix_list_ids, [80, 443]) : "${pair[0]}-${pair[1]}" => pair }

  security_group_id = aws_security_group.alb.id
  description       = each.value[1] == 80 ? "HTTP, redirected to HTTPS" : "HTTPS"
  ip_protocol       = "tcp"
  from_port         = each.value[1]
  to_port           = each.value[1]
  prefix_list_id    = each.value[0]
}

resource "aws_vpc_security_group_egress_rule" "alb_to_tasks" {
  security_group_id            = aws_security_group.alb.id
  description                  = "To the tasks"
  ip_protocol                  = "tcp"
  from_port                    = var.container_port
  to_port                      = var.container_port
  referenced_security_group_id = aws_security_group.tasks.id
}

resource "aws_security_group" "tasks" {
  name        = "${var.name}-tasks"
  description = "${var.name} tasks: from the load balancer only"
  vpc_id      = var.vpc_id
  tags        = var.tags
}

resource "aws_vpc_security_group_ingress_rule" "tasks_from_alb" {
  security_group_id            = aws_security_group.tasks.id
  description                  = "From the load balancer"
  ip_protocol                  = "tcp"
  from_port                    = var.container_port
  to_port                      = var.container_port
  referenced_security_group_id = aws_security_group.alb.id
}

resource "aws_vpc_security_group_egress_rule" "tasks_out" {
  for_each = toset([for p in var.egress_ports : tostring(p)])

  security_group_id = aws_security_group.tasks.id
  description       = "Outbound TCP ${each.key}"
  ip_protocol       = "tcp"
  from_port         = tonumber(each.key)
  to_port           = tonumber(each.key)
  cidr_ipv4         = "0.0.0.0/0"
}

# --- load balancer access logs -------------------------------------------

# ALB access logs support only SSE-S3, not KMS.
resource "aws_s3_bucket" "access_logs" {
  bucket_prefix = "${var.name}-alblogs-" # 37-character limit: 28 + 9
  force_destroy = var.force_destroy_access_logs
  tags          = var.tags
}

resource "aws_s3_bucket_ownership_controls" "access_logs" {
  bucket = aws_s3_bucket.access_logs.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "access_logs" {
  bucket                  = aws_s3_bucket.access_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "access_logs" {
  bucket = aws_s3_bucket.access_logs.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "access_logs" {
  bucket = aws_s3_bucket.access_logs.id
  rule {
    id     = "expire"
    status = "Enabled"
    filter {}
    expiration {
      days = var.access_log_retention_days
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

data "aws_iam_policy_document" "access_logs" {
  statement {
    sid       = "LoadBalancerDelivery"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.access_logs.arn}/alb/AWSLogs/${local.account}/*"]
    principals {
      type        = "AWS"
      identifiers = [data.aws_elb_service_account.current.arn]
    }
  }

  # Regions opened after August 2022 deliver as this service principal.
  statement {
    sid       = "LoadBalancerDeliveryNewRegions"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.access_logs.arn}/alb/AWSLogs/${local.account}/*"]
    principals {
      type        = "Service"
      identifiers = ["logdelivery.elasticloadbalancing.amazonaws.com"]
    }
  }

  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.access_logs.arn,
      "${aws_s3_bucket.access_logs.arn}/*",
    ]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "access_logs" {
  bucket     = aws_s3_bucket.access_logs.id
  policy     = data.aws_iam_policy_document.access_logs.json
  depends_on = [aws_s3_bucket_public_access_block.access_logs]
}

# --- load balancer -------------------------------------------------------

resource "aws_lb" "this" {
  name                       = "${var.name}-alb"
  load_balancer_type         = "application"
  internal                   = false
  subnets                    = var.public_subnet_ids
  security_groups            = [aws_security_group.alb.id]
  drop_invalid_header_fields = true
  desync_mitigation_mode     = "strictest"
  xff_header_processing_mode = "append"
  enable_deletion_protection = var.load_balancer_deletion_protection
  idle_timeout               = var.idle_timeout_seconds
  tags                       = var.tags

  access_logs {
    bucket  = aws_s3_bucket.access_logs.id
    prefix  = "alb"
    enabled = true
  }

  depends_on = [aws_s3_bucket_policy.access_logs]
}

resource "aws_lb_target_group" "this" {
  name_prefix          = substr(replace(var.name, "-", ""), 0, 6)
  port                 = var.container_port
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = var.vpc_id
  deregistration_delay = var.deregistration_delay_seconds
  tags                 = var.tags

  health_check {
    path                = var.health_check_path
    matcher             = "200"
    interval            = 10
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.this.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = var.ssl_policy
  certificate_arn   = var.certificate_arn
  tags              = var.tags

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }
}

resource "aws_lb_listener" "http_redirect" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"
  tags              = var.tags

  default_action {
    type = "redirect"
    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

resource "aws_wafv2_web_acl_association" "this" {
  count        = var.web_acl_arn == null ? 0 : 1
  resource_arn = aws_lb.this.arn
  web_acl_arn  = var.web_acl_arn
}

# --- service ---------------------------------------------------------------

resource "aws_ecs_service" "this" {
  name                               = var.name
  cluster                            = aws_ecs_cluster.this.id
  task_definition                    = aws_ecs_task_definition.this.arn
  desired_count                      = var.desired_count
  launch_type                        = "FARGATE"
  platform_version                   = "1.4.0"
  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200
  health_check_grace_period_seconds  = var.health_check_grace_seconds
  enable_execute_command             = var.enable_execute_command
  enable_ecs_managed_tags            = true
  propagate_tags                     = "SERVICE"
  # The apply fails, instead of reporting success, when the new tasks never
  # become healthy and the circuit breaker rolls back.
  wait_for_steady_state = true
  tags                  = var.tags

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  dynamic "alarms" {
    for_each = length(var.deployment_alarm_names) > 0 ? [1] : []
    content {
      enable      = true
      rollback    = true
      alarm_names = var.deployment_alarm_names
    }
  }

  network_configuration {
    subnets          = var.private_subnet_ids
    security_groups  = concat([aws_security_group.tasks.id], var.extra_security_group_ids)
    assign_public_ip = false
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.this.arn
    container_name   = local.container_name
    container_port   = var.container_port
  }

  lifecycle {
    # The scalable target below owns the count after creation.
    ignore_changes = [desired_count]
  }

  depends_on = [aws_lb_listener.https]
}

# Always present, so the service's desired count has one owner. Without
# autoscaling, min = max = desired_count.
resource "aws_appautoscaling_target" "this" {
  service_namespace  = "ecs"
  resource_id        = "service/${aws_ecs_cluster.this.name}/${aws_ecs_service.this.name}"
  scalable_dimension = "ecs:service:DesiredCount"
  min_capacity       = var.autoscaling == null ? var.desired_count : var.autoscaling.min_capacity
  max_capacity       = var.autoscaling == null ? var.desired_count : var.autoscaling.max_capacity

  lifecycle {
    precondition {
      condition     = var.autoscaling == null || (try(var.autoscaling.min_capacity, 0) >= 1 && try(var.autoscaling.max_capacity, 0) >= try(var.autoscaling.min_capacity, 0))
      error_message = "autoscaling needs 1 <= min_capacity <= max_capacity."
    }
  }
}

resource "aws_appautoscaling_policy" "cpu" {
  count              = var.autoscaling == null ? 0 : 1
  name               = "${var.name}-cpu"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.this.service_namespace
  resource_id        = aws_appautoscaling_target.this.resource_id
  scalable_dimension = aws_appautoscaling_target.this.scalable_dimension

  target_tracking_scaling_policy_configuration {
    target_value       = var.autoscaling.target_cpu_percent
    scale_in_cooldown  = 300
    scale_out_cooldown = 60
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
  }
}
