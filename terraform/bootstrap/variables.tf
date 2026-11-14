variable "account_id" {
  description = "The account this state bucket belongs to; any other account's credentials are refused."
  type        = string
  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id must be 12 digits."
  }
}

variable "region" {
  type = string
}

variable "bucket_name" {
  description = "Defaults to guardian-tfstate-<account>-<region>."
  type        = string
  default     = null
}

variable "admin_role_arns" {
  description = "Roles that administer the state key and may erase state history. Include the role you run the bootstrap with."
  type        = list(string)
}
