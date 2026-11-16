mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
  mock_data "aws_region" {
    defaults = { region = "us-east-1", name = "us-east-1" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_availability_zones" {
    defaults = { names = ["us-east-1a", "us-east-1b", "us-east-1c"] }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
  mock_data "aws_elb_service_account" {
    defaults = { arn = "arn:aws:iam::127311923021:root" }
  }
  mock_data "aws_iam_openid_connect_provider" {
    defaults = { arn = "arn:aws:iam::111122223333:oidc-provider/token.actions.githubusercontent.com" }
  }
}

variables {
  name               = "guardian-test"
  vpc_id             = "vpc-123"
  public_subnet_ids  = ["subnet-pa", "subnet-pb"]
  private_subnet_ids = ["subnet-a", "subnet-b"]
  kms_key_arn        = "arn:aws:kms:us-east-1:111122223333:key/11111111-2222-3333-4444-555555555555"
  image              = "ghcr.io/openzeppelin/guardian-coordinator@sha256:0000000000000000000000000000000000000000000000000000000000000000"
  certificate_arn    = "arn:aws:acm:us-east-1:111122223333:certificate/abc"
  secrets = {
    GUARDIAN_DATABASE_URL = { arn = "arn:aws:secretsmanager:us-east-1:111122223333:secret:db-AbCdEf", version_id = "v-1" }
  }
  ca_bundle = { secret_arn = "arn:aws:secretsmanager:us-east-1:111122223333:secret:ca-AbCdEf", path = "/etc/guardian/tls/rds-ca.pem" }
}

run "tasks_are_private_hardened_and_roll_back" {
  command = plan

  assert {
    condition     = one(aws_ecs_service.this.network_configuration).assign_public_ip == false
    error_message = "tasks must not get public IPs"
  }
  assert {
    condition     = one(aws_ecs_service.this.deployment_circuit_breaker).rollback
    error_message = "a failed deployment must roll back"
  }
  assert {
    condition     = aws_ecs_service.this.wait_for_steady_state
    error_message = "apply must wait for the deployment"
  }
  assert {
    condition     = !aws_ecs_service.this.enable_execute_command
    error_message = "ECS Exec is off by default"
  }
  assert {
    condition     = alltrue([for c in jsondecode(aws_ecs_task_definition.this.container_definitions) : c.readonlyRootFilesystem])
    error_message = "every container has a read-only root filesystem"
  }
  assert {
    condition     = one([for c in jsondecode(aws_ecs_task_definition.this.container_definitions) : c.user if c.name == "server"]) == "10001:10001"
    error_message = "the server runs as a non-root user"
  }
  assert {
    condition     = one([for c in jsondecode(aws_ecs_task_definition.this.container_definitions) : c.secrets[0].valueFrom if c.name == "server"]) == "arn:aws:secretsmanager:us-east-1:111122223333:secret:db-AbCdEf:::v-1"
    error_message = "a versioned secret is pinned to its version"
  }
  assert {
    condition     = one([for c in jsondecode(aws_ecs_task_definition.this.container_definitions) : c.dependsOn[0].condition if c.name == "server"]) == "SUCCESS"
    error_message = "the server starts only after its files are written"
  }
  assert {
    condition     = aws_lb.this.drop_invalid_header_fields && aws_lb.this.enable_deletion_protection
    error_message = "the load balancer drops invalid headers and is deletion-protected"
  }
  assert {
    condition     = one(aws_lb_listener.http_redirect.default_action).type == "redirect"
    error_message = "port 80 only redirects"
  }
  assert {
    condition     = aws_appautoscaling_target.this.min_capacity == 2 && aws_appautoscaling_target.this.max_capacity == 2
    error_message = "without autoscaling the count is pinned to desired_count"
  }
}

run "a_tag_is_not_a_deployable_image" {
  command = plan
  variables {
    image = "ghcr.io/openzeppelin/guardian-coordinator:latest"
  }
  expect_failures = [var.image]
}

run "credentials_in_a_plain_variable_are_refused" {
  command = plan
  variables {
    environment = { GUARDIAN_DATABASE_URL = "postgres://user:hunter2@db:5432/x" }
  }
  expect_failures = [var.environment]
}

run "invalid_fargate_size_is_refused" {
  command = plan
  variables {
    cpu    = 256
    memory = 4096
  }
  expect_failures = [aws_ecs_task_definition.this]
}

run "stop_timeout_must_outlast_draining" {
  command = plan
  variables {
    stop_timeout_seconds         = 30
    deregistration_delay_seconds = 30
  }
  expect_failures = [aws_ecs_task_definition.this]
}

run "a_variable_cannot_be_both_plain_and_secret" {
  command = plan
  variables {
    environment = { GUARDIAN_DATABASE_URL = "x" }
  }
  expect_failures = [aws_ecs_task_definition.this]
}

run "files_are_written_read_only_before_the_server_starts" {
  command = plan
  variables {
    files = {
      "/etc/guardian/config/stellar.json" = { secret_arn = "arn:aws:secretsmanager:us-east-1:111122223333:secret:stellar-AbCdEf", version_id = "v-2" }
      "/etc/guardian/config/evm.json"     = { secret_arn = "arn:aws:secretsmanager:us-east-1:111122223333:secret:evm-AbCdEf" }
    }
  }

  assert {
    condition     = length(one([for c in jsondecode(aws_ecs_task_definition.this.container_definitions) : c.mountPoints if c.name == "files-init"])) == 2
    error_message = "one volume per file directory (config and tls)"
  }
  assert {
    condition = one([for c in jsondecode(aws_ecs_task_definition.this.container_definitions) : c.command[2] if c.name == "files-init"]) == join(" && ", [
      "set -e", "umask 0222",
      "printf '%s\\n' \"$FILE_0\" > '/etc/guardian/config/evm.json'",
      "printf '%s\\n' \"$FILE_1\" > '/etc/guardian/config/stellar.json'",
      "printf '%s\\n' \"$FILE_2\" > '/etc/guardian/tls/rds-ca.pem'",
    ])
    error_message = "the init container writes every file, values only from the environment"
  }
  assert {
    condition     = one([for c in jsondecode(aws_ecs_task_definition.this.container_definitions) : c.secrets[1].valueFrom if c.name == "files-init"]) == "arn:aws:secretsmanager:us-east-1:111122223333:secret:stellar-AbCdEf:::v-2"
    error_message = "a versioned file secret is pinned to its version"
  }
  assert {
    condition     = alltrue([for m in one([for c in jsondecode(aws_ecs_task_definition.this.container_definitions) : c.mountPoints if c.name == "server"]) : m.readOnly if m.containerPath != "/tmp"])
    error_message = "the server mounts every file directory read-only"
  }
}

run "file_paths_outside_guardian_dirs_are_refused" {
  command = plan
  variables {
    files = {
      "/usr/local/bin/config.json" = { secret_arn = "arn:aws:secretsmanager:us-east-1:111122223333:secret:x-AbCdEf" }
    }
  }
  expect_failures = [var.files]
}

run "file_paths_with_shell_characters_are_refused" {
  command = plan
  variables {
    files = {
      "/etc/guardian/a'$(id).json" = { secret_arn = "arn:aws:secretsmanager:us-east-1:111122223333:secret:x-AbCdEf" }
    }
  }
  expect_failures = [var.files]
}

run "nested_file_directories_are_refused" {
  command = plan
  variables {
    files = {
      "/etc/guardian/a.json"    = { secret_arn = "arn:aws:secretsmanager:us-east-1:111122223333:secret:x-AbCdEf" }
      "/etc/guardian/tls/b.pem" = { secret_arn = "arn:aws:secretsmanager:us-east-1:111122223333:secret:y-AbCdEf" }
    }
  }
  expect_failures = [aws_ecs_task_definition.this]
}

run "a_ca_bundle_outside_guardian_dirs_is_refused" {
  command = plan
  variables {
    ca_bundle = { secret_arn = "arn:aws:secretsmanager:us-east-1:111122223333:secret:ca-AbCdEf", path = "/etc/ssl/certs/rds.pem" }
  }
  expect_failures = [var.ca_bundle]
}

run "the_ca_bundle_path_cannot_also_be_a_file" {
  command = plan
  variables {
    files = {
      "/etc/guardian/tls/rds-ca.pem" = { secret_arn = "arn:aws:secretsmanager:us-east-1:111122223333:secret:x-AbCdEf" }
    }
  }
  expect_failures = [aws_ecs_task_definition.this]
}

run "a_negative_or_fractional_count_is_refused" {
  command = plan
  variables {
    desired_count = 1.5
  }
  expect_failures = [var.desired_count]
}

run "zero_tasks_is_allowed" {
  command = plan
  variables {
    desired_count = 0
  }
  assert {
    condition     = aws_appautoscaling_target.this.max_capacity == 0
    error_message = "a service can be created with no task"
  }
}

run "the_metrics_sidecar_scrapes_loopback_and_publishes_only_declarations" {
  command = plan
  variables {
    metrics_sidecar = {
      namespace           = "Guardian/guardian-test"
      histogram_metrics   = ["app_request_duration_seconds"]
      metric_declarations = [{ metric_name_selectors = ["^app_build_info$"], dimensions = [[]] }]
    }
  }
  assert {
    condition     = one([for c in jsondecode(aws_ecs_task_definition.this.container_definitions) : c.essential if c.name == "metrics"]) == false
    error_message = "a dead collector does not stop the task"
  }
  assert {
    condition     = yamldecode(one([for e in one([for c in jsondecode(aws_ecs_task_definition.this.container_definitions) : c.environment if c.name == "metrics"]) : e.value if e.name == "AOT_CONFIG_CONTENT"])).receivers.prometheus.config.scrape_configs[0].static_configs[0].targets == ["127.0.0.1:9464"]
    error_message = "the collector scrapes the loopback endpoint"
  }
  assert {
    condition     = yamldecode(one([for e in one([for c in jsondecode(aws_ecs_task_definition.this.container_definitions) : c.environment if c.name == "metrics"]) : e.value if e.name == "AOT_CONFIG_CONTENT"])).receivers.prometheus.trim_metric_suffixes == false
    error_message = "counter names keep _total"
  }
  assert {
    condition     = yamldecode(one([for e in one([for c in jsondecode(aws_ecs_task_definition.this.container_definitions) : c.environment if c.name == "metrics"]) : e.value if e.name == "AOT_CONFIG_CONTENT"])).service.pipelines.metrics.processors == ["resourcedetection", "cumulativetodelta", "batch"]
    error_message = "histograms are converted to deltas"
  }
  assert {
    condition     = aws_cloudwatch_log_group.metrics[0].kms_key_id == var.kms_key_arn
    error_message = "the EMF group is encrypted"
  }
}

run "the_metrics_port_cannot_be_the_served_port" {
  command = plan
  variables {
    container_port = 9464
    metrics_sidecar = {
      namespace           = "Guardian/guardian-test"
      metric_declarations = [{ metric_name_selectors = ["^x$"], dimensions = [[]] }]
    }
  }
  expect_failures = [aws_ecs_task_definition.this]
}

run "a_sidecar_image_by_tag_is_refused" {
  command = plan
  variables {
    metrics_sidecar = {
      namespace           = "Guardian/guardian-test"
      image               = "public.ecr.aws/aws-observability/aws-otel-collector:latest"
      metric_declarations = [{ metric_name_selectors = ["^x$"], dimensions = [[]] }]
    }
  }
  expect_failures = [var.metrics_sidecar]
}

run "a_sidecar_without_declarations_is_refused" {
  command = plan
  variables {
    metrics_sidecar = {
      namespace           = "Guardian/guardian-test"
      metric_declarations = []
    }
  }
  expect_failures = [var.metrics_sidecar]
}

run "a_scrape_interval_the_heartbeat_cannot_count_is_refused" {
  command = plan
  variables {
    metrics_sidecar = {
      namespace           = "Guardian/guardian-test"
      scrape_seconds      = 300
      metric_declarations = [{ metric_name_selectors = ["^x$"], dimensions = [[]] }]
    }
  }
  expect_failures = [var.metrics_sidecar]
}

run "a_pinned_ca_bundle_version_reaches_the_task" {
  command = plan
  variables {
    ca_bundle = { secret_arn = "arn:aws:secretsmanager:us-east-1:111122223333:secret:ca-AbCdEf", version_id = "ca-2", path = "/etc/guardian/tls/rds-ca.pem" }
  }
  assert {
    condition     = contains([for c in jsondecode(aws_ecs_task_definition.this.container_definitions) : c.secrets[0].valueFrom if c.name == "files-init"], "arn:aws:secretsmanager:us-east-1:111122223333:secret:ca-AbCdEf:::ca-2")
    error_message = "the init container reads the pinned CA bundle version"
  }
}
