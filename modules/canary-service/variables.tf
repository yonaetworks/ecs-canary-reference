variable "name" {
  description = "Name prefix for every resource of the service."
  type        = string
}

variable "vpc_id" {
  description = "VPC where the load balancer and target groups live."
  type        = string
}

variable "alb_subnet_ids" {
  description = "Subnets for the load balancer (at least two Availability Zones)."
  type        = list(string)
}

variable "alb_ingress_cidrs" {
  description = "CIDR blocks allowed to reach the load balancer on port 80."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "cluster_arn" {
  description = "ECS cluster that runs the service."
  type        = string
}

variable "capacity_provider_name" {
  description = "EC2 capacity provider of the cluster."
  type        = string
}

variable "instance_sg_id" {
  description = "Security group of the container instances; the load balancer is allowed in on the dynamic port range."
  type        = string
}

variable "container_image" {
  description = "Initial container image. Later deployments change it outside Terraform."
  type        = string
}

variable "container_command" {
  description = "Optional command for the container. Null keeps the image's own command."
  type        = list(string)
  default     = null
}

variable "container_environment" {
  description = "Environment variables for the container."
  type        = map(string)
  default     = {}
}

variable "container_port" {
  description = "Port the container listens on."
  type        = number
  default     = 80
}

variable "health_check_path" {
  description = "Path the target groups use for health checks."
  type        = string
  default     = "/health"
}

variable "desired_count" {
  description = "Number of tasks of the service."
  type        = number
  default     = 2
}

variable "cpu" {
  description = "CPU units reserved for the container."
  type        = number
  default     = 128
}

variable "memory_reservation" {
  description = "Soft memory limit (MiB) of the container."
  type        = number
  default     = 64
}

variable "deployment_mode" {
  description = "canary = 0% (dark) -> canary_percent -> 100%; blue_green = 0% (dark) -> 100%."
  type        = string
  default     = "canary"

  validation {
    condition     = contains(["canary", "blue_green"], var.deployment_mode)
    error_message = "deployment_mode must be \"canary\" or \"blue_green\"."
  }
}

variable "canary_percent" {
  description = "Share of production traffic sent to the new revision in the canary step."
  type        = number
  default     = 50

  validation {
    condition     = var.canary_percent > 0 && var.canary_percent < 100
    error_message = "canary_percent must be greater than 0 and less than 100."
  }
}

variable "canary_bake_time_in_minutes" {
  description = "Minutes ECS observes the canary step before it can shift the rest of the traffic."
  type        = number
  default     = 2
}

variable "bake_time_in_minutes" {
  description = "Minutes both revisions keep running after 100% of the traffic moved, before the old one is removed."
  type        = number
  default     = 5
}

variable "require_approval" {
  description = "Add a PAUSE hook before every production traffic shift, released from the pipeline."
  type        = bool
  default     = true
}

variable "approval_timeout_in_minutes" {
  description = "How long a pause waits for a decision."
  type        = number
  default     = 60
}

variable "approval_timeout_action" {
  description = "What ECS does when a pause times out: ROLLBACK or CONTINUE."
  type        = string
  default     = "ROLLBACK"

  validation {
    condition     = contains(["ROLLBACK", "CONTINUE"], var.approval_timeout_action)
    error_message = "approval_timeout_action must be ROLLBACK or CONTINUE."
  }
}

variable "dark_release" {
  description = "How the team reaches the new revision before it gets production traffic: by HTTP header or by host name."
  type = object({
    type         = string
    header_name  = optional(string, "Dark-Release")
    header_value = optional(string, "true")
    host         = optional(string)
  })
  default = { type = "header" }

  validation {
    condition     = contains(["header", "host"], var.dark_release.type)
    error_message = "dark_release.type must be \"header\" or \"host\"."
  }

  validation {
    condition     = var.dark_release.type != "host" || var.dark_release.host != null
    error_message = "dark_release.host is required when dark_release.type is \"host\"."
  }
}

variable "tags" {
  description = "Tags for every resource."
  type        = map(string)
  default     = {}
}
