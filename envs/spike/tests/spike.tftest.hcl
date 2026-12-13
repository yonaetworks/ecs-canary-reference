mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { region = "us-east-1", name = "us-east-1" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_availability_zones" {
    defaults = { names = ["us-east-1a", "us-east-1b"] }
  }
  mock_data "aws_ssm_parameter" {
    defaults = { value = "ami-0123456789abcdef0" }
  }
}

variables {
  alb_ingress_cidrs = ["203.0.113.10/32"]
  budget_email      = "owner@example.com"
}

run "spike_is_a_fifty_percent_canary_with_a_long_pause" {
  command = plan

  assert {
    condition     = module.service.service_name == "canary-lab-spike"
    error_message = "the spike service must be named canary-lab-spike"
  }
  assert {
    condition     = module.service.deployment_strategy == "CANARY" && module.service.canary_percent == 50
    error_message = "the spike must use the CANARY strategy at 50%"
  }
  assert {
    condition     = module.service.approval_timeout_in_minutes == 120
    error_message = "the pause must wait 120 minutes so it does not roll back while the owner is reading"
  }
}

run "spike_app_answers_its_version_and_health" {
  command = plan

  assert {
    condition     = strcontains(join(" ", module.service.container_command), "nginx -g 'daemon off;'")
    error_message = "the container must run nginx in the foreground"
  }
  assert {
    condition     = strcontains(join(" ", module.service.container_command), "location = /health")
    error_message = "the container must serve /health"
  }
  assert {
    condition     = strcontains(join(" ", module.service.container_command), "$VERSION")
    error_message = "the container must answer the VERSION environment value on /"
  }
}

run "budget_alert_is_ten_usd_a_month" {
  command = plan

  assert {
    condition     = aws_budgets_budget.monthly.limit_amount == "10" && aws_budgets_budget.monthly.limit_unit == "USD"
    error_message = "the budget must be 10 USD"
  }
  assert {
    condition     = aws_budgets_budget.monthly.time_unit == "MONTHLY" && aws_budgets_budget.monthly.budget_type == "COST"
    error_message = "the budget must be a monthly cost budget"
  }
  assert {
    condition     = contains(tolist(one(aws_budgets_budget.monthly.notification).subscriber_email_addresses), "owner@example.com")
    error_message = "the budget alert must email budget_email"
  }
}

run "load_balancer_only_accepts_single_addresses" {
  command = plan

  variables {
    alb_ingress_cidrs = ["0.0.0.0/0"]
  }

  expect_failures = [var.alb_ingress_cidrs]
}
