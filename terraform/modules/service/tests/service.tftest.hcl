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
    error_message = "the server starts only after the CA bundle is written"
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
