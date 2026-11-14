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
  name           = "guardian-test"
  kms_key_arn    = "arn:aws:kms:us-east-1:111122223333:key/11111111-2222-3333-4444-555555555555"
  push_role_arns = ["arn:aws:iam::111122223333:role/ci-mirror"]
}

run "tags_are_immutable_scanned_and_encrypted" {
  command = plan

  assert {
    condition     = aws_ecr_repository.this.image_tag_mutability == "IMMUTABLE"
    error_message = "a tag must always name the same image"
  }
  assert {
    condition     = one(aws_ecr_repository.this.image_scanning_configuration).scan_on_push
    error_message = "images are scanned on push"
  }
  assert {
    condition     = one(aws_ecr_repository.this.encryption_configuration).encryption_type == "KMS" && one(aws_ecr_repository.this.encryption_configuration).kms_key == var.kms_key_arn
    error_message = "images are encrypted with the stack key"
  }
  assert {
    condition     = contains(flatten([for c in data.aws_iam_policy_document.this[0].statement[0].condition : tolist(c.values)]), "arn:aws:iam::111122223333:role/ci-mirror")
    error_message = "only the CI role may push"
  }
}

run "no_push_roles_no_policy" {
  command = plan
  variables {
    push_role_arns = []
  }
  assert {
    condition     = length(aws_ecr_repository_policy.this) == 0
    error_message = "no deny policy without push roles"
  }
}
