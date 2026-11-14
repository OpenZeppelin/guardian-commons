variable "create_provider" {
  description = "Create the account's GitHub OIDC provider. Only one per account may exist; set false in every other stack of the account."
  type        = bool
  default     = false
}

variable "role_name" {
  description = "For example guardian-coordinator-prod-deploy."
  type        = string
}

variable "repository" {
  description = "owner/name of the repository whose workflow assumes the role."
  type        = string
  validation {
    condition     = can(regex("^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$", var.repository))
    error_message = "repository must be owner/name."
  }
}

variable "environment" {
  description = "GitHub environment the job must run in. Protect it in GitHub (required reviewers, deployment branches); the role trusts nothing else."
  type        = string
}

variable "additional_environments" {
  description = "Other GitHub environments of the same workflow that may assume the role, for example a reviewer-free `<env>-plan` whose job publishes the plan that the protected environment's reviewers then approve."
  type        = list(string)
  default     = []
}

variable "workflow_path" {
  description = "The one workflow file allowed to assume the role, for example .github/workflows/deploy.yml."
  type        = string
  validation {
    condition     = can(regex("^\\.github/workflows/[A-Za-z0-9._-]+\\.ya?ml$", var.workflow_path))
    error_message = "workflow_path must be a file under .github/workflows/."
  }
}

variable "workflow_refs" {
  description = "Refs the workflow file may run from (glob), for example [\"refs/heads/main\"] or [\"refs/tags/v*\"]."
  type        = list(string)
  default     = ["refs/heads/main"]
}

variable "state_bucket_arn" {
  type = string
}

variable "state_key_prefix" {
  description = "The role reads and writes state only under this prefix, for example guardian-coordinator-prod/, matching the backend key <stack name>/terraform.tfstate."
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9._/-]*/$", var.state_key_prefix))
    error_message = "state_key_prefix must be a path ending in /."
  }
}

variable "state_kms_key_arn" {
  type = string
}

variable "policy_arns" {
  description = "What the role may change in AWS to apply the stack. Required: there is no default grant."
  type        = list(string)
  validation {
    condition     = length(var.policy_arns) > 0
    error_message = "Name at least one policy; the module grants nothing beyond state access on its own."
  }
}

variable "permissions_boundary_arn" {
  description = "Boundary on the role itself, capping whatever policy_arns grant."
  type        = string
  default     = null
}

variable "max_session_seconds" {
  type    = number
  default = 3600
}

variable "tags" {
  type    = map(string)
  default = {}
}
