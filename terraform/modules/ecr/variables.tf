variable "name" {
  description = "Repository name."
  type        = string
}

variable "kms_key_arn" {
  type = string
}

variable "keep_images" {
  description = "Tagged images kept; older ones expire. Keep enough to roll back to."
  type        = number
  default     = 100
}

variable "push_role_arns" {
  description = "Roles that may push (the CI image-mirror role). Everyone else in the account may only pull."
  type        = list(string)
  default     = []
}

variable "tags" {
  type    = map(string)
  default = {}
}
