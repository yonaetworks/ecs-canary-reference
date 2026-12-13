output "alb_dns_name" {
  description = "Public DNS name of the load balancer."
  value       = aws_lb.this.dns_name
}

output "service_name" {
  description = "Name of the ECS service."
  value       = aws_ecs_service.this.name
}

output "task_family" {
  description = "Task definition family; the pipeline registers new revisions of it."
  value       = aws_ecs_task_definition.this.family
}

output "dark_release" {
  description = "How to reach the new revision before it gets production traffic."
  value       = var.dark_release
}

output "execution_role_arn" {
  description = "Task execution role (the pipeline passes it to new revisions)."
  value       = aws_iam_role.execution.arn
}

output "deployment_strategy" {
  description = "Native ECS deployment strategy of the service."
  value       = aws_ecs_service.this.deployment_configuration[0].strategy
}

output "canary_percent" {
  description = "Production traffic percent of the canary step (null in blue_green mode)."
  value       = var.deployment_mode == "canary" ? var.canary_percent : null
}

output "approval_timeout_in_minutes" {
  description = "Minutes a pause waits for a decision before its timeout action (null without approvals)."
  value       = var.require_approval ? var.approval_timeout_in_minutes : null
}

output "container_command" {
  description = "Command of the app container (null when the image's own command is used)."
  value       = var.container_command
}
