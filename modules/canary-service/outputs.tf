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
