variable "name" {
  type = string
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,30}[a-z0-9]$", var.name))
    error_message = "name must be 4 to 32 characters of lowercase letters, digits and hyphens."
  }
}

variable "cidr_block" {
  description = "VPC range; split into /20s for public, private and database subnets, so /16 is expected."
  type        = string
  default     = "10.40.0.0/16"
  validation {
    condition     = can(cidrnetmask(var.cidr_block)) && tonumber(split("/", var.cidr_block)[1]) <= 18
    error_message = "cidr_block must be a valid IPv4 range of /18 or larger."
  }
}

variable "az_count" {
  description = "Availability zones to spread over. The load balancer and the database subnet group need at least two."
  type        = number
  default     = 2
  validation {
    condition     = var.az_count >= 2 && var.az_count <= 3
    error_message = "az_count must be 2 or 3."
  }
}

variable "single_nat_gateway" {
  description = "One NAT gateway for all zones: cheaper, but an outage of that zone cuts every task's egress. Keep false in production."
  type        = bool
  default     = false
}

variable "interface_endpoints" {
  description = "AWS services reached through private endpoints instead of the NAT, for example [\"secretsmanager\", \"logs\", \"ecr.api\", \"ecr.dkr\", \"kms\", \"sts\"]. Each costs per zone per hour."
  type        = list(string)
  default     = []
}

variable "kms_key_arn" {
  description = "Key for the flow log group (modules/kms)."
  type        = string
}

variable "flow_log_retention_days" {
  type    = number
  default = 90
}

variable "tags" {
  type    = map(string)
  default = {}
}
