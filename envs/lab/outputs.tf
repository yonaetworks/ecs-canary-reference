output "url" {
  description = "Production URL."
  value       = "http://${module.service.alb_dns_name}/"
}

output "dark_release_hint" {
  description = "How to reach the new revision during the dark review."
  value = module.service.dark_release.type == "header" ? (
    "curl -H '${module.service.dark_release.header_name}: ${module.service.dark_release.header_value}' http://${module.service.alb_dns_name}/"
  ) : "curl -H 'Host: ${module.service.dark_release.host}' http://${module.service.alb_dns_name}/"
}

output "github_variables" {
  description = "Repository variables the deploy workflow needs."
  value = {
    AWS_REGION      = var.aws_region
    AWS_ROLE_ARN    = module.deployer.role_arn
    ECR_REPOSITORY  = module.deployer.ecr_repository_url
    ECS_CLUSTER     = module.cluster.cluster_name
    ECS_SERVICE     = module.service.service_name
    TASK_FAMILY     = module.service.task_family
    DEPLOYMENT_MODE = var.deployment_mode
  }
}
