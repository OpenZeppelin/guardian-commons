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
  role_name         = "guardian-test-deploy"
  repository        = "OpenZeppelin/guardian-coordinator"
  environment       = "prod"
  workflow_path     = ".github/workflows/deploy.yml"
  workflow_refs     = ["refs/heads/main"]
  state_bucket_arn  = "arn:aws:s3:::guardian-tfstate-111122223333-us-east-1"
  state_key_prefix  = "guardian-test/"
  state_kms_key_arn = "arn:aws:kms:us-east-1:111122223333:key/11111111-2222-3333-4444-555555555555"
  policy_arns       = ["arn:aws:iam::111122223333:policy/guardian-test-apply"]
}

run "trust_is_bound_to_environment_workflow_and_ref" {
  command = plan

  assert {
    condition     = output.trusted_subjects == ["repo:OpenZeppelin/guardian-coordinator:environment:prod:job_workflow_ref:OpenZeppelin/guardian-coordinator/.github/workflows/deploy.yml@refs/heads/main"]
    error_message = "unexpected trusted subject"
  }
  assert {
    condition     = flatten([for c in data.aws_iam_policy_document.trust.statement[0].condition : tolist(c.values) if endswith(c.variable, ":aud")]) == ["sts.amazonaws.com"]
    error_message = "the audience must be checked"
  }
}

run "state_access_is_this_stack_only" {
  command = plan

  assert {
    condition     = one([for s in data.aws_iam_policy_document.state.statement : s.resources if s.sid == "ReadWriteState"]) == toset(["arn:aws:s3:::guardian-tfstate-111122223333-us-east-1/guardian-test/*"])
    error_message = "state writes must be limited to the stack prefix"
  }
  assert {
    condition     = one([for s in data.aws_iam_policy_document.state.statement : s.resources if s.sid == "ReleaseLock"]) == toset(["arn:aws:s3:::guardian-tfstate-111122223333-us-east-1/guardian-test/*.tflock"])
    error_message = "only lock files may be deleted"
  }
  assert {
    condition     = contains(flatten([for s in data.aws_iam_policy_document.state.statement : flatten([for c in s.condition : tolist(c.values)]) if s.sid == "ListThisStackOnly"]), "env:/*")
    error_message = "init must be able to list the workspace prefix"
  }
  assert {
    condition     = contains(flatten([for s in data.aws_iam_policy_document.state.statement : tolist(s.actions)]), "s3:GetBucketVersioning")
    error_message = "bin/tf checks bucket versioning with this role"
  }
}

run "no_default_grant" {
  command = plan
  variables {
    policy_arns = []
  }
  expect_failures = [var.policy_arns]
}

run "a_plan_environment_is_trusted_with_the_same_binding" {
  command = plan
  variables {
    additional_environments = ["prod-plan"]
  }
  assert {
    condition = toset(output.trusted_subjects) == toset([
      "repo:OpenZeppelin/guardian-coordinator:environment:prod:job_workflow_ref:OpenZeppelin/guardian-coordinator/.github/workflows/deploy.yml@refs/heads/main",
      "repo:OpenZeppelin/guardian-coordinator:environment:prod-plan:job_workflow_ref:OpenZeppelin/guardian-coordinator/.github/workflows/deploy.yml@refs/heads/main",
    ])
    error_message = "each environment is bound to the same workflow file and refs"
  }
}
