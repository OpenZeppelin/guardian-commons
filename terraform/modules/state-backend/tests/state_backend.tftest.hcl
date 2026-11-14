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
  bucket_name             = "guardian-tfstate-111122223333-us-east-1"
  kms_key_arn             = "arn:aws:kms:us-east-1:111122223333:key/11111111-2222-3333-4444-555555555555"
  history_admin_role_arns = ["arn:aws:iam::111122223333:role/admin"]
}

run "state_is_versioned_encrypted_and_private" {
  command = plan

  assert {
    condition     = aws_s3_bucket_versioning.state.versioning_configuration[0].status == "Enabled"
    error_message = "state must be versioned"
  }
  assert {
    condition     = one([for r in aws_s3_bucket_server_side_encryption_configuration.state.rule : one(r.apply_server_side_encryption_by_default).sse_algorithm]) == "aws:kms"
    error_message = "state must be encrypted with KMS"
  }
  assert {
    condition     = alltrue([aws_s3_bucket_public_access_block.state.block_public_acls, aws_s3_bucket_public_access_block.state.block_public_policy, aws_s3_bucket_public_access_block.state.ignore_public_acls, aws_s3_bucket_public_access_block.state.restrict_public_buckets])
    error_message = "state must block every form of public access"
  }
  assert {
    condition     = toset([for s in data.aws_iam_policy_document.state.statement : s.sid]) == toset(["DenyInsecureTransport", "DenyOldTls", "DenyNonKmsEncryption", "DenyOtherEncryptionKeys", "OnlyAdminsEraseHistory"])
    error_message = "the bucket policy lost a deny"
  }
  assert {
    condition     = contains(one([for s in data.aws_iam_policy_document.state.statement : s if s.sid == "OnlyAdminsEraseHistory"]).actions, "s3:DeleteObjectVersion")
    error_message = "deleting state history must be denied to non-admins"
  }
  assert {
    condition     = contains(flatten([for c in one([for s in data.aws_iam_policy_document.state.statement : s if s.sid == "OnlyAdminsEraseHistory"]).condition : tolist(c.values)]), "arn:aws:iam::111122223333:role/admin")
    error_message = "the admin role must be exempt"
  }
}

run "admins_are_required" {
  command = plan
  variables {
    history_admin_role_arns = []
  }
  expect_failures = [var.history_admin_role_arns]
}

run "short_history_is_refused" {
  command = plan
  variables {
    noncurrent_version_retention_days = 30
  }
  expect_failures = [var.noncurrent_version_retention_days]
}
