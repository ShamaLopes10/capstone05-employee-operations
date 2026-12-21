variable "aws_region" {
  description = "Approved AWS sandbox region"
  type        = string
}

variable "project_name" {
  description = "Unique project name"
  type        = string
}

variable "owner" {
  description = "Learner ID"
  type        = string
}

variable "environment" {
  type    = string
  default = "dev"
}

variable "expiry" {
  description = "Sandbox resource expiry date"
  type        = string
}

variable "vpc_cidr" {
  type    = string
  default = "10.10.0.0/16"
}

variable "admin_cidr" {
  description = "Approved public IP address with /32"
  type        = string
}

variable "container_port" {
  description = "Application port from provided README"
  type        = number
}

variable "image_digest" {
  description = "Immutable ECR image digest"
  type        = string
  default     = ""
}

variable "enable_workload" {
  description = "Enable ALB and ECS deployment"
  type        = bool
  default     = false
}

variable "certificate_arn" {
  description = "Existing ACM certificate ARN"
  type        = string
  default     = ""
}

variable "token_reload_seconds" {
  type    = number
  default = 60
}

variable "alert_email" {
  type = string
}

variable "budget_usd" {
  type = number
}
