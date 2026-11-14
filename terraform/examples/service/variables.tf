variable "account_id" {
  type = string
  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id must be 12 digits."
  }
}

variable "region" {
  type = string
}

variable "name" {
  description = "Stack name, for example guardian-coordinator-prod."
  type        = string
}

variable "stage" {
  type = string
  validation {
    condition     = contains(["dev", "staging", "prod"], var.stage)
    error_message = "stage must be dev, staging or prod."
  }
}

variable "image" {
  description = "Server image by digest. CI passes the digest it built and verified."
  type        = string
}

variable "certificate_arn" {
  type = string
}

variable "ca_bundle_file" {
  description = "Path, relative to this directory, of the regional RDS CA bundle committed with the stack."
  type        = string
}

variable "environment" {
  type    = map(string)
  default = {}
}

variable "slack" {
  type = object({
    team_id    = string
    channel_id = string
  })
  default = null
}

variable "github" {
  description = "Deploy role for this stack's GitHub environment; null to manage the role elsewhere."
  type = object({
    create_provider  = bool
    repository       = string
    environment      = string
    workflow_path    = string
    workflow_refs    = list(string)
    state_bucket_arn = string
    state_kms_key    = string
    policy_arns      = list(string)
  })
  default = null
}

variable "gate_deployments_on_alarms" {
  description = "Roll a deployment back when the 5xx-rate alarm fires during it. Turn on after the first apply has created the alarms."
  type        = bool
  default     = false
}

variable "throwaway" {
  description = "A stack that may be destroyed without ceremony: single NAT, no standby, no deletion protection, no final snapshot. Never for prod."
  type        = bool
  default     = false
  validation {
    condition     = !(var.throwaway && var.stage == "prod")
    error_message = "A prod stack cannot be throwaway."
  }
}
