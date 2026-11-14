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
}
mock_provider "random" {}

variables {
  account_id      = "111122223333"
  region          = "us-east-1"
  name            = "guardian-example"
  stage           = "prod"
  image           = "ghcr.io/openzeppelin/guardian-coordinator@sha256:0000000000000000000000000000000000000000000000000000000000000000"
  certificate_arn = "arn:aws:acm:us-east-1:111122223333:certificate/abc"
  ca_bundle_file  = "envs/example/rds-ca.pem"
}

run "prod_wires_every_module" {
  command = plan

  assert {
    condition     = module.postgres.instance_identifier == "guardian-example-postgres"
    error_message = "the database is part of the stack"
  }
}

run "prod_cannot_be_throwaway" {
  command = plan
  variables {
    throwaway = true
  }
  expect_failures = [var.throwaway]
}
