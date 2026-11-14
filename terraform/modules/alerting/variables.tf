variable "name" {
  description = "Stack name; alarms are <name>-<alarm>."
  type        = string
}

variable "kms_key_arn" {
  description = "Encrypts the alarm topic (modules/kms grants CloudWatch the use it needs)."
  type        = string
}

variable "slack" {
  description = "AWS Chatbot target. The Slack workspace must be authorized once in the Chatbot console first."
  type = object({
    team_id    = string
    channel_id = string
  })
  default = null
}

variable "email_addresses" {
  description = "Addresses subscribed to the alarm topic; each must confirm the subscription email."
  type        = list(string)
  default     = []
}

variable "load_balancer_arn_suffix" {
  type = string
}

variable "target_group_arn_suffix" {
  type = string
}

variable "cluster_name" {
  type = string
}

variable "service_name" {
  type = string
}

variable "log_group_name" {
  description = "Server log group; error and panic lines are counted."
  type        = string
}

variable "db_instance_identifier" {
  description = "RDS instance to watch; null for none."
  type        = string
  default     = null
}

variable "db_allocated_storage_gb" {
  description = "Allocated storage, for the free-space alarm."
  type        = number
  default     = 20
}

variable "thresholds" {
  description = "Override any alarm threshold."
  type = object({
    target_5xx_percent      = optional(number, 5)
    min_requests_for_rate   = optional(number, 20)
    p99_latency_seconds     = optional(number, 2)
    load_balancer_5xx_count = optional(number, 10)
    cpu_percent             = optional(number, 85)
    memory_percent          = optional(number, 85)
    error_log_lines         = optional(number, 10)
    db_cpu_percent          = optional(number, 80)
    db_free_storage_percent = optional(number, 15)
    db_freeable_memory_mb   = optional(number, 128)
  })
  default = {}
}

variable "tags" {
  type    = map(string)
  default = {}
}
