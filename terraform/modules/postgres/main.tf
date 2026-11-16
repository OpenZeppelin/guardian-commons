locals {
  identifier = "${var.name}-postgres"
  log_types  = ["postgresql", "upgrade"]

  # Memory (GiB) of the common Graviton classes. max_connections is set
  # explicitly from it, so a product can check pool size times tasks against a
  # known number instead of RDS's formula hidden in the default parameter group.
  class_memory_gib = {
    "db.t4g.micro"  = 1, "db.t4g.small" = 2, "db.t4g.medium" = 4, "db.t4g.large" = 8,
    "db.t4g.xlarge" = 16, "db.t4g.2xlarge" = 32,
    "db.m6g.large"  = 8, "db.m6g.xlarge" = 16, "db.m6g.2xlarge" = 32, "db.m6g.4xlarge" = 64,
    "db.m7g.large"  = 8, "db.m7g.xlarge" = 16, "db.m7g.2xlarge" = 32, "db.m7g.4xlarge" = 64,
    "db.r6g.large"  = 16, "db.r6g.xlarge" = 32, "db.r6g.2xlarge" = 64,
    "db.r7g.large"  = 16, "db.r7g.xlarge" = 32, "db.r7g.2xlarge" = 64,
  }
  # RDS's default is LEAST(DBInstanceClassMemory / 9531392, 5000), where
  # DBInstanceClassMemory is the class memory minus what the OS and RDS
  # reserve, a larger share on small classes. 80% of nominal stays at or below
  # AWS's figure on every class here (about 180 on db.t4g.small).
  max_connections = coalesce(
    var.max_connections,
    try(min(5000, floor(local.class_memory_gib[var.instance_class] * 1073741824 * 0.8 / 9531392)), null),
    0,
  )
}

# Clients join this group; the database group admits it and nothing else.
# Two groups instead of one list of client groups, so the service and the
# database can be created in either order.
resource "aws_security_group" "client" {
  name        = "${local.identifier}-client"
  description = "Members may connect to ${local.identifier}"
  vpc_id      = var.vpc_id
  tags        = var.tags
}

resource "aws_vpc_security_group_egress_rule" "client_to_db" {
  security_group_id            = aws_security_group.client.id
  description                  = "Postgres"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.db.id
}

# No egress rules: the instance answers connections and starts none.
resource "aws_security_group" "db" {
  name        = local.identifier
  description = "${local.identifier}: Postgres from the client group only"
  vpc_id      = var.vpc_id
  tags        = var.tags
}

resource "aws_vpc_security_group_ingress_rule" "db_from_clients" {
  security_group_id            = aws_security_group.db.id
  description                  = "Postgres from client group"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.client.id
}

resource "aws_db_subnet_group" "this" {
  name       = local.identifier
  subnet_ids = var.subnet_ids
  tags       = var.tags
}

resource "aws_db_parameter_group" "this" {
  name_prefix = "${local.identifier}-"
  family      = "postgres${var.engine_version}"
  tags        = var.tags

  parameter {
    name  = "rds.force_ssl"
    value = "1"
  }
  parameter {
    name  = "ssl_min_protocol_version"
    value = "TLSv1.2"
  }
  parameter {
    name  = "password_encryption"
    value = "scram-sha-256"
  }
  parameter {
    name  = "log_min_duration_statement"
    value = tostring(var.log_min_duration_ms)
  }
  parameter {
    name  = "log_connections"
    value = "1"
  }
  parameter {
    name  = "log_disconnections"
    value = "1"
  }
  # Static: takes effect at the instance's next reboot. With apply_immediately
  # off, an instance class change (which reboots) also waits for the
  # maintenance window, so after raising either, the output describes the
  # instance only once that has happened.
  parameter {
    name         = "max_connections"
    value        = tostring(local.max_connections)
    apply_method = "pending-reboot"
  }

  lifecycle {
    create_before_destroy = true
    precondition {
      condition     = local.max_connections > 0
      error_message = "instance_class ${var.instance_class} is not in this module's memory table; set max_connections."
    }
  }
}

# RDS creates these on first export without encryption or retention; created
# here first, they are encrypted and expire.
resource "aws_cloudwatch_log_group" "exports" {
  for_each          = toset(local.log_types)
  name              = "/aws/rds/instance/${local.identifier}/${each.key}"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.kms_key_arn
  tags              = var.tags
}

data "aws_iam_policy_document" "monitoring_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["monitoring.rds.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "monitoring" {
  name               = "${local.identifier}-monitoring"
  assume_role_policy = data.aws_iam_policy_document.monitoring_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "monitoring" {
  role       = aws_iam_role.monitoring.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}

# Unreserved URL characters only, so the password needs no escaping in the URL.
resource "random_password" "master" {
  length           = 40
  special          = true
  override_special = "-_.~"
  keepers = {
    version = var.password_version
  }
}

# A destroyed stack leaves its final snapshot behind; a fresh suffix per
# instance lets the same stack be destroyed again later.
resource "random_id" "final_snapshot" {
  byte_length = 4
}

resource "aws_db_instance" "this" {
  identifier     = local.identifier
  engine         = "postgres"
  engine_version = var.engine_version
  instance_class = var.instance_class

  db_name  = var.database_name
  username = var.username
  password = random_password.master.result

  allocated_storage     = var.allocated_storage_gb
  max_allocated_storage = var.max_allocated_storage_gb
  storage_type          = "gp3"
  storage_encrypted     = true
  kms_key_id            = var.kms_key_arn

  multi_az               = var.multi_az
  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false
  network_type           = "IPV4"
  parameter_group_name   = aws_db_parameter_group.this.name
  ca_cert_identifier     = "rds-ca-rsa2048-g1"

  backup_retention_period   = var.backup_retention_days
  backup_window             = var.backup_window
  maintenance_window        = var.maintenance_window
  copy_tags_to_snapshot     = true
  delete_automated_backups  = false
  deletion_protection       = var.deletion_protection
  skip_final_snapshot       = var.skip_final_snapshot
  final_snapshot_identifier = var.skip_final_snapshot ? null : "${local.identifier}-final-${random_id.final_snapshot.hex}"

  auto_minor_version_upgrade  = true
  allow_major_version_upgrade = false
  apply_immediately           = false

  enabled_cloudwatch_logs_exports       = local.log_types
  performance_insights_enabled          = true
  performance_insights_kms_key_id       = var.kms_key_arn
  performance_insights_retention_period = 7
  monitoring_interval                   = 60
  monitoring_role_arn                   = aws_iam_role.monitoring.arn

  iam_database_authentication_enabled = false

  tags = var.tags

  depends_on = [aws_cloudwatch_log_group.exports]
}

resource "aws_secretsmanager_secret" "database_url" {
  # A prefix, because a deleted secret keeps its name for the recovery window
  # and a re-created stack would collide with it.
  name_prefix             = "${var.name}/database-url-"
  description             = "Postgres URL for ${var.name}, sslmode=verify-full"
  kms_key_id              = var.kms_key_arn
  recovery_window_in_days = var.secret_recovery_window_days
  tags                    = var.tags
}

resource "aws_secretsmanager_secret_version" "database_url" {
  secret_id = aws_secretsmanager_secret.database_url.id
  secret_string = format(
    "postgres://%s:%s@%s:%d/%s?sslmode=verify-full&sslrootcert=%s",
    var.username,
    random_password.master.result,
    aws_db_instance.this.address,
    aws_db_instance.this.port,
    var.database_name,
    var.ca_bundle_path,
  )
}

resource "aws_secretsmanager_secret" "ca_bundle" {
  name_prefix             = "${var.name}/database-ca-bundle-"
  description             = "RDS CA bundle the ${var.name} server verifies the database against"
  kms_key_id              = var.kms_key_arn
  recovery_window_in_days = var.secret_recovery_window_days
  tags                    = var.tags
}

resource "aws_secretsmanager_secret_version" "ca_bundle" {
  secret_id     = aws_secretsmanager_secret.ca_bundle.id
  secret_string = trimspace(var.ca_bundle_pem)
}
