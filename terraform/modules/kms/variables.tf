variable "name" {
  description = "Stack name; the key alias is alias/<name>."
  type        = string
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,30}[a-z0-9]$", var.name))
    error_message = "name must be 4 to 32 characters of lowercase letters, digits and hyphens, starting with a letter."
  }
}

variable "deletion_window_in_days" {
  description = "Days a scheduled key deletion waits before it happens. Everything the key encrypted is unreadable after."
  type        = number
  default     = 30
  validation {
    condition     = var.deletion_window_in_days >= 7 && var.deletion_window_in_days <= 30
    error_message = "deletion_window_in_days must be 7 to 30."
  }
}

variable "admin_role_arns" {
  description = "IAM role ARNs or ARN patterns that may administer the key (rotate, change the policy, schedule deletion). The account root statement keeps IAM policies working, so these are in addition to whatever IAM grants."
  type        = list(string)
  default     = []
}

variable "tags" {
  type    = map(string)
  default = {}
}
