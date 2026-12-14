output "alb_dns_names" {
  description = "Load balancer address of each environment (HTTP)."
  value = {
    lab-nonprod = module.nonprod.alb_dns_name
    lab-prod    = module.prod.alb_dns_name
  }
}

output "dark_routes" {
  description = "How to reach the new revision before it gets production traffic."
  value = {
    lab-nonprod = "curl -H 'Host: dark.nonprod.lab.test' http://${module.nonprod.alb_dns_name}/"
    lab-prod    = "curl -H 'Dark-Release: true' http://${module.prod.alb_dns_name}/"
  }
}

output "github_variables" {
  description = "Repository variables the deploy workflows read (gh variable set NAME --body VALUE)."
  value = {
    AWS_REGION                  = var.aws_region
    AWS_ROLE_ARN                = module.deployer.role_arn
    ECR_REPOSITORY_URL          = aws_ecr_repository.app.repository_url
    LAB_NONPROD_ECS_CLUSTER     = module.cluster.cluster_name
    LAB_NONPROD_ECS_SERVICE     = module.nonprod.service_name
    LAB_NONPROD_TASK_FAMILY     = module.nonprod.task_family
    LAB_NONPROD_DEPLOYMENT_MODE = "blue_green"
    LAB_PROD_ECS_CLUSTER        = module.cluster.cluster_name
    LAB_PROD_ECS_SERVICE        = module.prod.service_name
    LAB_PROD_TASK_FAMILY        = module.prod.task_family
    LAB_PROD_DEPLOYMENT_MODE    = "canary"
  }
}
