variable "bucket_name" {
  description = "Globally unique bucket name, for example guardian-tfstate-<account id>-<region>."
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.bucket_name))
    error_message = "bucket_name must be a valid S3 bucket name."
  }
}

variable "kms_key_arn" {
  description = "Customer-managed key that encrypts every state object (modules/kms)."
  type        = string
  validation {
    condition     = can(regex("^arn:aws[a-z-]*:kms:", var.kms_key_arn))
    error_message = "kms_key_arn must be a KMS key ARN."
  }
}

variable "history_admin_role_arns" {
  description = "Roles allowed to delete state versions or change versioning, lifecycle, encryption or the bucket policy. Everyone else is denied, including deploy roles, so a leaked deploy credential cannot erase state history."
  type        = list(string)
  validation {
    condition     = length(var.history_admin_role_arns) > 0
    error_message = "Name at least one admin role, including the role you apply this module with; otherwise the next apply is denied changing the bucket policy and only the root user can recover."
  }
}

variable "noncurrent_version_retention_days" {
  description = "How long previous state versions are kept. They are the only way back from a bad apply or a corrupted state."
  type        = number
  default     = 365
  validation {
    condition     = var.noncurrent_version_retention_days >= 90
    error_message = "Keep previous state versions for at least 90 days."
  }
}

variable "tags" {
  type    = map(string)
  default = {}
}
