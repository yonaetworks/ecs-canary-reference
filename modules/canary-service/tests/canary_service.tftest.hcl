mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { region = "us-east-1", name = "us-east-1" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

variables {
  name                   = "demo"
  vpc_id                 = "vpc-0123456789abcdef0"
  alb_subnet_ids         = ["subnet-aaaa1111", "subnet-bbbb2222"]
  cluster_arn            = "arn:aws:ecs:us-east-1:111122223333:cluster/demo"
  capacity_provider_name = "demo-cp"
  instance_sg_id         = "sg-0123456789abcdef0"
  container_image        = "public.ecr.aws/nginx/nginx:stable"
}

run "canary_mode_is_zero_fifty_hundred_with_pauses" {
  command = plan

  assert {
    condition     = aws_ecs_service.this.deployment_configuration[0].strategy == "CANARY"
    error_message = "canary mode must use the native CANARY strategy"
  }
  assert {
    condition     = aws_ecs_service.this.deployment_configuration[0].canary_configuration[0].canary_percent == 50
    error_message = "the canary step must send 50% of production traffic by default"
  }
  assert {
    condition = alltrue([
      for h in aws_ecs_service.this.deployment_configuration[0].lifecycle_hook :
      h.target_type == "PAUSE" && join(",", h.lifecycle_stages) == "PRE_PRODUCTION_TRAFFIC_SHIFT"
    ]) && length(aws_ecs_service.this.deployment_configuration[0].lifecycle_hook) == 1
    error_message = "exactly one PAUSE hook at PRE_PRODUCTION_TRAFFIC_SHIFT (pauses before 50% and before 100%)"
  }
}

run "blue_green_mode_skips_the_fifty_percent_step" {
  command = plan
  variables {
    deployment_mode = "blue_green"
  }

  assert {
    condition     = aws_ecs_service.this.deployment_configuration[0].strategy == "BLUE_GREEN"
    error_message = "blue_green mode must use the native BLUE_GREEN strategy"
  }
  assert {
    condition     = length(aws_ecs_service.this.deployment_configuration[0].canary_configuration) == 0
    error_message = "blue_green mode must not configure a canary step"
  }
  assert {
    condition     = length(aws_ecs_service.this.deployment_configuration[0].lifecycle_hook) == 1
    error_message = "blue_green mode keeps the approval pause before the cutover"
  }
}

run "approvals_can_be_disabled" {
  command = plan
  variables {
    require_approval = false
  }

  assert {
    condition     = length(aws_ecs_service.this.deployment_configuration[0].lifecycle_hook) == 0
    error_message = "require_approval = false must not add a pause hook"
  }
}

run "matches_ec2_bridge_with_instance_target_groups" {
  command = plan

  assert {
    condition     = aws_ecs_task_definition.this.network_mode == "bridge"
    error_message = "the task definition must use bridge network mode"
  }
  assert {
    condition     = aws_lb_target_group.blue.target_type == "instance" && aws_lb_target_group.green.target_type == "instance"
    error_message = "both target groups must be of type instance"
  }
  assert {
    condition     = jsondecode(aws_ecs_task_definition.this.container_definitions)[0].portMappings[0].hostPort == 0
    error_message = "the container must use a dynamic host port"
  }
}

run "dark_release_by_header" {
  command = plan

  assert {
    condition     = one(aws_lb_listener_rule.dark.condition[*].http_header[0].http_header_name) == "Dark-Release"
    error_message = "the default dark route must match the Dark-Release header"
  }
  assert {
    condition     = aws_lb_listener_rule.dark.priority < aws_lb_listener_rule.production.priority
    error_message = "the dark rule must be evaluated before the production rule"
  }
}

run "dark_release_by_host" {
  command = plan
  variables {
    dark_release = { type = "host", host = "dark.example.test" }
  }

  assert {
    condition     = one(flatten(aws_lb_listener_rule.dark.condition[*].host_header[0].values)) == "dark.example.test"
    error_message = "a host dark route must match the given host"
  }
}

run "rejects_unknown_mode" {
  command = plan
  variables {
    deployment_mode = "rolling"
  }
  expect_failures = [var.deployment_mode]
}

run "rejects_canary_percent_out_of_range" {
  command = plan
  variables {
    canary_percent = 100
  }
  expect_failures = [var.canary_percent]
}

run "command_and_environment_reach_the_container" {
  command = plan

  variables {
    container_command     = ["sh", "-c", "echo hi"]
    container_environment = { VERSION = "v1", ANOTHER = "x" }
  }

  assert {
    condition     = jsondecode(aws_ecs_task_definition.this.container_definitions)[0].command == ["sh", "-c", "echo hi"]
    error_message = "container_command must reach the container definition"
  }
  assert {
    condition = jsondecode(aws_ecs_task_definition.this.container_definitions)[0].environment == [
      { name = "ANOTHER", value = "x" },
      { name = "VERSION", value = "v1" },
    ]
    error_message = "container_environment must reach the container as name/value pairs sorted by name"
  }
}

run "no_command_by_default" {
  command = plan

  assert {
    condition     = !contains(keys(jsondecode(aws_ecs_task_definition.this.container_definitions)[0]), "command")
    error_message = "without container_command the image's own command must be kept"
  }
}
