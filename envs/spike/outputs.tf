output "alb_dns_name" {
  description = "Load balancer address (HTTP)."
  value       = module.service.alb_dns_name
}

output "cluster_name" {
  value = module.cluster.cluster_name
}

output "service_name" {
  value = module.service.service_name
}

output "task_family" {
  value = module.service.task_family
}

output "alb_ingress_cidrs" {
  value = var.alb_ingress_cidrs
}
