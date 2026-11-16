variable "name" {
  description = "Stack name; the instance is <name>-postgres."
  type        = string
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,30}[a-z0-9]$", var.name))
    error_message = "name must be 4 to 32 characters of lowercase letters, digits and hyphens."
  }
}

variable "vpc_id" {
  type = string
}

variable "subnet_ids" {
  description = "Database-tier subnets (modules/network database_subnet_ids), in at least two zones."
  type        = list(string)
  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "subnet_ids needs subnets in at least two availability zones."
  }
}

variable "kms_key_arn" {
  description = "Key for storage, snapshots, Performance Insights, logs and the secrets (modules/kms)."
  type        = string
}

variable "ca_bundle_pem" {
  description = "PEM bundle of the RDS certificate authorities for the region, committed in the product repo after checking it against https://truststore.pki.rds.amazonaws.com. The server verifies the database certificate and host name against it (sslmode=verify-full)."
  type        = string
  validation {
    condition     = startswith(trimspace(var.ca_bundle_pem), "-----BEGIN CERTIFICATE-----") && length(var.ca_bundle_pem) < 60000
    error_message = "ca_bundle_pem must be a PEM certificate bundle under 60 KB (use the regional bundle, not the global one)."
  }
}

variable "ca_bundle_path" {
  description = "Where the service mounts the bundle; part of the database URL."
  type        = string
  default     = "/etc/guardian/tls/rds-ca.pem"
}

variable "engine_version" {
  description = "Postgres major version. Minor versions upgrade in the maintenance window."
  type        = string
  default     = "17"
  validation {
    condition     = can(regex("^1[4-9]$", var.engine_version))
    error_message = "engine_version must be a major version, 14 or newer."
  }
}

variable "instance_class" {
  type    = string
  default = "db.t4g.small"
}

variable "max_connections" {
  description = "Postgres max_connections. null derives it from instance_class's memory, at or below RDS's default (about 180 on db.t4g.small); required for a class this module does not list. Three are reserved for superusers."
  type        = number
  default     = null
  validation {
    condition     = var.max_connections == null || (try(var.max_connections, 0) >= 25 && try(var.max_connections, 0) <= 5000)
    error_message = "max_connections must be between 25 and 5000."
  }
}

variable "allocated_storage_gb" {
  type    = number
  default = 20
}

variable "max_allocated_storage_gb" {
  description = "Storage autoscaling ceiling."
  type        = number
  default     = 200
}

variable "multi_az" {
  description = "A standby in a second zone with automatic failover. Turn off only for throwaway stacks."
  type        = bool
  default     = true
}

variable "backup_retention_days" {
  description = "Automated backup and point-in-time-recovery window."
  type        = number
  default     = 14
  validation {
    condition     = var.backup_retention_days >= 1 && var.backup_retention_days <= 35
    error_message = "backup_retention_days must be 1 to 35; backups cannot be turned off."
  }
}

variable "deletion_protection" {
  description = "Refuse to delete the instance. Turn off only for throwaway stacks, and only in the apply before a destroy."
  type        = bool
  default     = true
}

variable "skip_final_snapshot" {
  description = "Delete without a final snapshot. Only for throwaway stacks."
  type        = bool
  default     = false
}

variable "database_name" {
  type    = string
  default = "guardian"
  validation {
    condition     = can(regex("^[a-z][a-z0-9_]{0,62}$", var.database_name))
    error_message = "database_name must be a lowercase Postgres identifier."
  }
}

variable "username" {
  type    = string
  default = "guardian"
  validation {
    condition     = can(regex("^[a-z][a-z0-9_]{0,62}$", var.username)) && !contains(["postgres", "admin", "rdsadmin"], var.username)
    error_message = "username must be a lowercase identifier other than a reserved name."
  }
}

variable "password_version" {
  description = "Bump to rotate the master password; the URL secret changes in the same apply. Running tasks keep their connections until restarted."
  type        = number
  default     = 1
}

variable "maintenance_window" {
  type    = string
  default = "sun:04:00-sun:05:00"
}

variable "backup_window" {
  type    = string
  default = "02:00-03:00"
}

variable "log_min_duration_ms" {
  description = "Log statements slower than this; -1 turns it off."
  type        = number
  default     = 1000
}

variable "log_retention_days" {
  type    = number
  default = 90
}

variable "secret_recovery_window_days" {
  description = "Days a deleted secret can still be restored."
  type        = number
  default     = 30
  validation {
    condition     = var.secret_recovery_window_days >= 7 && var.secret_recovery_window_days <= 30
    error_message = "secret_recovery_window_days must be 7 to 30; immediate deletion is not allowed."
  }
}

variable "tags" {
  type    = map(string)
  default = {}
}
