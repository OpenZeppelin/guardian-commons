terraform {
  # use_lockfile (S3-native locking) needs 1.10; 1.12 for the variable
  # validations the modules use.
  required_version = ">= 1.12.0"

  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }

  # Partial configuration: bin/bootstrap-state passes the bucket, key, region
  # and KMS key. The first apply runs with a local override and is migrated
  # into the bucket it creates.
  backend "s3" {}
}

provider "aws" {
  region              = var.region
  allowed_account_ids = [var.account_id]

  default_tags {
    tags = {
      Stack     = "terraform-state"
      ManagedBy = "terraform"
      Source    = "guardian-commons/terraform/bootstrap"
    }
  }
}
