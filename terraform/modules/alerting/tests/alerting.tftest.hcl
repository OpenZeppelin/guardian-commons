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
  name                     = "guardian-test"
  kms_key_arn              = "arn:aws:kms:us-east-1:111122223333:key/11111111-2222-3333-4444-555555555555"
  load_balancer_arn_suffix = "app/guardian-test-alb/abc"
  target_group_arn_suffix  = "targetgroup/guard/def"
  cluster_name             = "guardian-test"
  service_name             = "guardian-test"
  log_group_name           = "/ecs/guardian-test"
  db_instance_identifier   = "guardian-test-postgres"
}

run "topic_is_encrypted_and_every_alarm_notifies" {
  command = plan

  assert {
    condition     = aws_sns_topic.alarms.kms_master_key_id == var.kms_key_arn
    error_message = "the alarm topic is encrypted"
  }
  assert {
    condition     = length(output.alarm_names) == 11
    error_message = "8 service alarms and 3 database alarms"
  }
  assert {
    condition     = aws_cloudwatch_metric_alarm.no_healthy_targets.treat_missing_data == "breaching"
    error_message = "no data from the load balancer means down, not fine"
  }
  assert {
    condition     = aws_cloudwatch_metric_alarm.db_free_storage[0].threshold == 20 * 1073741824 * 15 / 100
    error_message = "free-storage threshold is 15% of the allocation"
  }
}

run "no_database_no_database_alarms" {
  command = plan
  variables {
    db_instance_identifier = null
  }
  assert {
    condition     = length(output.alarm_names) == 8
    error_message = "database alarms only with a database"
  }
}

run "a_missing_heartbeat_is_an_alarm" {
  command = plan
  variables {
    metrics_heartbeat = { namespace = "Guardian/guardian-test", metric_name = "build_info" }
  }
  assert {
    condition     = one([for q in aws_cloudwatch_metric_alarm.metrics_missing[0].metric_query : q.expression if q.id == "ratio"]) == "IF(FILL(running, 0) > 0, FILL(samples, 0) / (FILL(running, 0) * 5 + 0.000001), 1)"
    error_message = "heartbeat samples are counted against running tasks, so one task's dead collector shows"
  }
}

run "a_scrape_interval_that_does_not_divide_five_minutes_is_refused" {
  command = plan
  variables {
    metrics_heartbeat = { namespace = "Guardian/guardian-test", metric_name = "build_info", scrape_seconds = 45 }
  }
  expect_failures = [var.metrics_heartbeat]
}
