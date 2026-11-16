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

mock_provider "random" {}

variables {
  name          = "guardian-test"
  vpc_id        = "vpc-123"
  subnet_ids    = ["subnet-a", "subnet-b"]
  kms_key_arn   = "arn:aws:kms:us-east-1:111122223333:key/11111111-2222-3333-4444-555555555555"
  ca_bundle_pem = "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n"
}

run "defaults_are_production_safe" {
  command = plan

  assert {
    condition     = aws_db_instance.this.multi_az && aws_db_instance.this.deletion_protection && !aws_db_instance.this.skip_final_snapshot
    error_message = "defaults must be multi-AZ, deletion-protected, with a final snapshot"
  }
  assert {
    condition     = aws_db_instance.this.storage_encrypted && aws_db_instance.this.kms_key_id == var.kms_key_arn
    error_message = "storage must be encrypted with the stack key"
  }
  assert {
    condition     = !aws_db_instance.this.publicly_accessible && !aws_db_instance.this.apply_immediately
    error_message = "the instance must be private and change only in the maintenance window"
  }
  assert {
    condition     = aws_db_instance.this.backup_retention_period == 14
    error_message = "backups default to 14 days"
  }
  assert {
    condition     = one([for p in aws_db_parameter_group.this.parameter : p.value if p.name == "rds.force_ssl"]) == "1"
    error_message = "the server must refuse unencrypted connections"
  }
  assert {
    condition     = aws_secretsmanager_secret.database_url.recovery_window_in_days >= 7
    error_message = "a deleted secret must be recoverable"
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.db_from_clients.from_port == 5432 && aws_vpc_security_group_ingress_rule.db_from_clients.ip_protocol == "tcp"
    error_message = "the database admits Postgres from its client group only"
  }
}

run "global_bundle_or_garbage_is_refused" {
  command = plan
  variables {
    ca_bundle_pem = "not a certificate"
  }
  expect_failures = [var.ca_bundle_pem]
}

run "backups_cannot_be_turned_off" {
  command = plan
  variables {
    backup_retention_days = 0
  }
  expect_failures = [var.backup_retention_days]
}

run "immediate_secret_deletion_is_refused" {
  command = plan
  variables {
    secret_recovery_window_days = 0
  }
  expect_failures = [var.secret_recovery_window_days]
}

run "max_connections_follows_the_instance_class" {
  command = plan
  assert {
    condition     = output.max_connections == 180 && one([for p in aws_db_parameter_group.this.parameter : p.value if p.name == "max_connections"]) == "180"
    error_message = "db.t4g.small gets at most RDS's default, set explicitly"
  }
}

run "an_unlisted_class_needs_max_connections" {
  command = plan
  variables {
    instance_class = "db.x2g.large"
  }
  expect_failures = [aws_db_parameter_group.this]
}

run "max_connections_can_be_set" {
  command = plan
  variables {
    instance_class  = "db.x2g.large"
    max_connections = 1000
  }
  assert {
    condition     = output.max_connections == 1000
    error_message = "an explicit value wins"
  }
}
