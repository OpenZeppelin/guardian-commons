variable "name" {
  description = "Stack name; prefixes every resource."
  type        = string
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,26}[a-z0-9]$", var.name))
    error_message = "name must be 4 to 28 characters of lowercase letters, digits and hyphens (the load balancer name is <name>-alb, at most 32)."
  }
}

variable "vpc_id" {
  type = string
}

variable "public_subnet_ids" {
  description = "Subnets for the load balancer (modules/network public_subnet_ids)."
  type        = list(string)
}

variable "private_subnet_ids" {
  description = "Subnets for the tasks (modules/network private_subnet_ids). Tasks never get public IPs."
  type        = list(string)
}

variable "kms_key_arn" {
  description = "Key for logs and the secrets the tasks read (modules/kms)."
  type        = string
}

# --- the container ---------------------------------------------------------

variable "image" {
  description = "Image pinned by digest (repo@sha256:...). Terraform owns the task definition, so a deploy is an apply with a new digest; a tag would let the running image change without a plan."
  type        = string
  validation {
    condition     = can(regex("@sha256:[0-9a-f]{64}$", var.image))
    error_message = "image must be pinned by digest: <repository>@sha256:<64 hex>."
  }
}

variable "container_port" {
  type    = number
  default = 8080
}

variable "container_user" {
  description = "Numeric uid:gid the process runs as. Never root."
  type        = string
  default     = "10001:10001"
  validation {
    condition     = can(regex("^[1-9][0-9]*:[0-9]+$", var.container_user))
    error_message = "container_user must be a numeric uid:gid with a non-zero uid."
  }
}

variable "cpu" {
  description = "Task CPU units (256, 512, 1024, 2048, 4096)."
  type        = number
  default     = 512
  validation {
    condition     = contains([256, 512, 1024, 2048, 4096], var.cpu)
    error_message = "cpu must be 256, 512, 1024, 2048 or 4096."
  }
}

variable "memory" {
  description = "Task memory in MiB, valid for the chosen cpu."
  type        = number
  default     = 1024
}

variable "cpu_architecture" {
  type    = string
  default = "X86_64"
  validation {
    condition     = contains(["X86_64", "ARM64"], var.cpu_architecture)
    error_message = "cpu_architecture must be X86_64 or ARM64."
  }
}

variable "environment" {
  description = "Plain environment variables. Anything secret goes in `secrets`."
  type        = map(string)
  default     = {}
  validation {
    condition     = alltrue([for v in values(var.environment) : !can(regex("://[^/@\\s]*:[^/@\\s]*@", v))])
    error_message = "An environment value holds credentials in a URL; pass it through `secrets` instead."
  }
}

variable "secrets" {
  description = "Environment variables read from Secrets Manager at task start. `version_id` pins a version so a task never starts with a value newer than the one this apply wrote; `json_key` picks one key of a JSON secret."
  type = map(object({
    arn        = string
    version_id = optional(string)
    json_key   = optional(string)
  }))
  default = {}
}

variable "ca_bundle" {
  description = "A PEM bundle (from modules/postgres `ca_bundle`) written by an init container to a read-only volume at `path` before the server starts. With version_id, the task reads that version, so a new bundle replaces running tasks."
  type = object({
    secret_arn = string
    version_id = optional(string)
    path       = string
  })
  default = null
  validation {
    condition     = var.ca_bundle == null || can(regex("^/(etc|run)/guardian(/[A-Za-z0-9][A-Za-z0-9._-]*)+$", try(var.ca_bundle.path, "")))
    error_message = "ca_bundle.path must be under /etc/guardian/ or /run/guardian/."
  }
}

variable "files" {
  description = "Files written from Secrets Manager by the init container before the server starts, keyed by absolute path; read-only for the server. For configuration documents that hold credentials (RPC URLs with API keys, allowlists). Each directory becomes its own volume, so directories must not nest."
  type = map(object({
    secret_arn = string
    version_id = optional(string)
    json_key   = optional(string)
  }))
  default = {}
  validation {
    # Under /etc/guardian or /run/guardian only: a volume mounted on any other
    # directory would hide what the image keeps there (binaries, TLS roots).
    condition     = alltrue([for p in keys(var.files) : can(regex("^/(etc|run)/guardian(/[A-Za-z0-9][A-Za-z0-9._-]*)+$", p))])
    error_message = "files paths must be under /etc/guardian/ or /run/guardian/, of letters, digits, dot, dash and underscore, each part starting with a letter or digit."
  }
}

variable "metrics_sidecar" {
  description = <<-EOT
    An AWS Distro for OpenTelemetry collector in the task that scrapes the
    server's Prometheus endpoint on 127.0.0.1 (tasks share one network
    namespace, so the endpoint stays loopback-only) and publishes the declared
    metrics to CloudWatch as EMF events in `/ecs/<name>/metrics`. Only metrics
    matching a declaration are published; each name and dimension set is one
    custom metric, so declare only bounded labels. List the Prometheus
    histograms in `histogram_metrics`: the exporter converts counters to
    per-period deltas but not histograms, whose sum and count would otherwise
    be lifetime totals. null for none.
  EOT
  type = object({
    namespace         = string
    port              = optional(number, 9464)
    path              = optional(string, "/metrics")
    scrape_seconds    = optional(number, 60)
    histogram_metrics = optional(list(string), [])
    metric_declarations = list(object({
      metric_name_selectors = list(string)
      dimensions            = list(list(string))
    }))
    # v0.49.0. On a bump, check that metric name normalization is still off
    # (trim_metric_suffixes below): with it on, counters lose `_total` and
    # stop matching their declarations, silently.
    image = optional(string, "public.ecr.aws/aws-observability/aws-otel-collector:v0.49.0@sha256:d2bdfff2c377c3d71d78bd5d9ce9862fd535b12134a5739d87a07801297cf9fd")
  })
  default = null
  validation {
    condition     = var.metrics_sidecar == null || can(regex("@sha256:[0-9a-f]{64}$", try(var.metrics_sidecar.image, "")))
    error_message = "metrics_sidecar.image must be pinned by digest."
  }
  validation {
    condition     = var.metrics_sidecar == null || (contains([10, 15, 20, 30, 60], try(var.metrics_sidecar.scrape_seconds, 0)) && length(try(var.metrics_sidecar.metric_declarations, [])) > 0)
    error_message = "metrics_sidecar needs at least one metric declaration, and scrape_seconds of 10, 15, 20, 30 or 60 (modules/alerting's heartbeat alarm counts whole scrapes per 5 minutes)."
  }
}

variable "init_image" {
  description = "Image of the CA-bundle init container, pinned by digest."
  type        = string
  default     = "public.ecr.aws/docker/library/alpine:3.20@sha256:d9e853e87e55526f6b2917df91a2115c36dd7c696a35be12163d44e6e2a4b6bc"
  validation {
    condition     = can(regex("@sha256:[0-9a-f]{64}$", var.init_image))
    error_message = "init_image must be pinned by digest."
  }
}

variable "task_role_policies" {
  description = "Extra permissions for the server process itself, as inline policy documents keyed by a name known at plan time (for example reading a key document from Secrets Manager at startup). Empty means none."
  type        = map(string)
  default     = {}
}

variable "extra_security_group_ids" {
  description = "Groups the tasks also join, for example modules/postgres client_security_group_id."
  type        = list(string)
  default     = []
}

variable "egress_ports" {
  description = "TCP ports the tasks may open to the internet (chain RPCs, AWS APIs). The database is reached through its client group, not this list."
  type        = list(number)
  default     = [443]
}

# --- shutdown and health ---------------------------------------------------

variable "health_check_path" {
  description = "Readiness path: 200 only when the server can serve, and non-200 from the moment it starts shutting down."
  type        = string
  default     = "/ready"
}

variable "deregistration_delay_seconds" {
  description = "How long the load balancer keeps sending in-flight requests to a draining task."
  type        = number
  default     = 30
}

variable "stop_timeout_seconds" {
  description = "Time between SIGTERM and SIGKILL. Must exceed the deregistration delay, and the server's own shutdown grace must fit inside it."
  type        = number
  default     = 60
  validation {
    condition     = var.stop_timeout_seconds >= 2 && var.stop_timeout_seconds <= 120
    error_message = "stop_timeout_seconds must be 2 to 120 (the Fargate maximum)."
  }
}

variable "health_check_grace_seconds" {
  type    = number
  default = 60
}

# --- capacity --------------------------------------------------------------

variable "desired_count" {
  description = "Task count when autoscaling is off (and the initial count when it is on). Two or more keeps the service up through a zone or task failure; 0 creates the service without starting tasks (a first apply before its secrets hold values)."
  type        = number
  default     = 2
  validation {
    condition     = var.desired_count >= 0 && floor(var.desired_count) == var.desired_count
    error_message = "desired_count must be a whole number, 0 or more."
  }
}

variable "autoscaling" {
  description = "Target tracking on CPU. null keeps desired_count fixed."
  type = object({
    min_capacity       = number
    max_capacity       = number
    target_cpu_percent = optional(number, 60)
  })
  default = null
}

variable "enable_execute_command" {
  description = "ECS Exec (a shell in a running task). Off in production: it bypasses every other control on the task."
  type        = bool
  default     = false
}

variable "deployment_alarm_names" {
  description = "CloudWatch alarms that roll a deployment back when they fire during it, on top of the circuit breaker. They must already exist, and must not breach on missing data, or a first deployment rolls back while its tasks are still starting."
  type        = list(string)
  default     = []
}

# --- load balancer ---------------------------------------------------------

variable "certificate_arn" {
  description = "ACM certificate for the HTTPS listener. Required: there is no plain-HTTP listener, only a redirect."
  type        = string
}

variable "ingress_cidrs" {
  description = "Who may reach the load balancer. Behind a CDN, list only the CDN's ranges or use ingress_prefix_list_ids, or the CDN can be bypassed."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "ingress_prefix_list_ids" {
  description = "Managed prefix lists allowed to reach the load balancer, instead of or on top of ingress_cidrs."
  type        = list(string)
  default     = []
}

variable "ssl_policy" {
  type    = string
  default = "ELBSecurityPolicy-TLS13-1-2-2021-06"
}

variable "web_acl_arn" {
  description = "WAFv2 web ACL to attach to the load balancer; null for none."
  type        = string
  default     = null
}

variable "load_balancer_deletion_protection" {
  type    = bool
  default = true
}

variable "idle_timeout_seconds" {
  type    = number
  default = 60
}

variable "access_log_retention_days" {
  type    = number
  default = 90
}

variable "log_retention_days" {
  description = "Server log retention."
  type        = number
  default     = 365
  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.log_retention_days)
    error_message = "log_retention_days must be a value CloudWatch Logs accepts."
  }
}

variable "force_destroy_access_logs" {
  description = "Let a destroy empty the access-log bucket. Only for throwaway stacks."
  type        = bool
  default     = false
}

variable "tags" {
  type    = map(string)
  default = {}
}
