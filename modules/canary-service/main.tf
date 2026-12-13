data "aws_region" "current" {}

locals {
  strategy = var.deployment_mode == "canary" ? "CANARY" : "BLUE_GREEN"
}

# ---------------------------------------------------------------------------
# Load balancer: one listener, a production rule and a dark (test) rule.
# ECS rewrites the forward weights of both rules during a deployment.
# ---------------------------------------------------------------------------

resource "aws_security_group" "alb" {
  name        = "${var.name}-alb"
  description = "Load balancer of ${var.name}"
  vpc_id      = var.vpc_id
  tags        = var.tags
}

resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  for_each          = toset(var.alb_ingress_cidrs)
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = each.value
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

resource "aws_vpc_security_group_egress_rule" "alb_to_instances" {
  security_group_id            = aws_security_group.alb.id
  referenced_security_group_id = var.instance_sg_id
  ip_protocol                  = "tcp"
  from_port                    = 32768
  to_port                      = 65535
}

# bridge mode with hostPort 0: Docker picks a port from the ephemeral range.
resource "aws_vpc_security_group_ingress_rule" "instances_from_alb" {
  security_group_id            = var.instance_sg_id
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = 32768
  to_port                      = 65535
}

resource "aws_lb" "this" {
  name               = var.name
  load_balancer_type = "application"
  internal           = false
  security_groups    = [aws_security_group.alb.id]
  subnets            = var.alb_subnet_ids
  tags               = var.tags
}

resource "aws_lb_target_group" "blue" {
  name                 = "${var.name}-blue"
  vpc_id               = var.vpc_id
  target_type          = "instance"
  protocol             = "HTTP"
  port                 = var.container_port
  deregistration_delay = 10

  health_check {
    path                = var.health_check_path
    interval            = 10
    healthy_threshold   = 2
    unhealthy_threshold = 2
    matcher             = "200"
  }

  tags = var.tags
}

resource "aws_lb_target_group" "green" {
  name                 = "${var.name}-green"
  vpc_id               = var.vpc_id
  target_type          = "instance"
  protocol             = "HTTP"
  port                 = var.container_port
  deregistration_delay = 10

  health_check {
    path                = var.health_check_path
    interval            = 10
    healthy_threshold   = 2
    unhealthy_threshold = 2
    matcher             = "200"
  }

  tags = var.tags
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "no route"
      status_code  = "404"
    }
  }

  tags = var.tags
}

resource "aws_lb_listener_rule" "production" {
  listener_arn = aws_lb_listener.http.arn
  priority     = 20

  action {
    type = "forward"
    forward {
      target_group {
        arn    = aws_lb_target_group.blue.arn
        weight = 100
      }
      target_group {
        arn    = aws_lb_target_group.green.arn
        weight = 0
      }
    }
  }

  condition {
    path_pattern {
      values = ["/*"]
    }
  }

  # ECS owns the weights once the service exists.
  lifecycle {
    ignore_changes = [action]
  }

  tags = var.tags
}

resource "aws_lb_listener_rule" "dark" {
  listener_arn = aws_lb_listener.http.arn
  priority     = 10

  action {
    type = "forward"
    forward {
      target_group {
        arn    = aws_lb_target_group.blue.arn
        weight = 100
      }
      target_group {
        arn    = aws_lb_target_group.green.arn
        weight = 0
      }
    }
  }

  dynamic "condition" {
    for_each = var.dark_release.type == "header" ? [1] : []
    content {
      http_header {
        http_header_name = var.dark_release.header_name
        values           = [var.dark_release.header_value]
      }
    }
  }

  dynamic "condition" {
    for_each = var.dark_release.type == "host" ? [1] : []
    content {
      host_header {
        values = [var.dark_release.host]
      }
    }
  }

  lifecycle {
    ignore_changes = [action]
  }

  tags = var.tags
}

# ---------------------------------------------------------------------------
# IAM: the infrastructure role lets ECS rewrite the listener rules; the
# execution role lets the agent pull the image and write logs.
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "ecs_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "infrastructure" {
  name               = "${var.name}-ecs-infrastructure"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "infrastructure" {
  role       = aws_iam_role.infrastructure.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonECSInfrastructureRolePolicyForLoadBalancers"
}

data "aws_iam_policy_document" "tasks_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "execution" {
  name               = "${var.name}-task-execution"
  assume_role_policy = data.aws_iam_policy_document.tasks_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "execution" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# ---------------------------------------------------------------------------
# Task definition and service.
# ---------------------------------------------------------------------------

resource "aws_cloudwatch_log_group" "this" {
  name              = "/ecs/${var.name}"
  retention_in_days = 7
  tags              = var.tags
}

resource "aws_ecs_task_definition" "this" {
  family                   = var.name
  network_mode             = "bridge"
  requires_compatibilities = ["EC2"]
  execution_role_arn       = aws_iam_role.execution.arn

  container_definitions = jsonencode([
    merge(var.container_command == null ? {} : { command = var.container_command }, {
      name                                               = "app"
      image                                              = var.container_image
      essential                                          = true
      cpu                                                = var.cpu
      memoryReservation                                  = var.memory_reservation
      portMappings = [
        { containerPort = var.container_port, hostPort = 0, protocol = "tcp" }
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.this.name
          awslogs-region        = data.aws_region.current.region
          awslogs-stream-prefix = "app"
        }
      }
      environment = [for k in sort(keys(var.container_environment)) : { name = k, value = var.container_environment[k] }]
    })
  ])

  tags = var.tags
}

resource "aws_ecs_service" "this" {
  name                              = var.name
  cluster                           = var.cluster_arn
  task_definition                   = aws_ecs_task_definition.this.arn
  desired_count                     = var.desired_count
  health_check_grace_period_seconds = 30

  capacity_provider_strategy {
    capacity_provider = var.capacity_provider_name
    weight            = 1
  }

  deployment_controller {
    type = "ECS"
  }

  deployment_configuration {
    strategy             = local.strategy
    bake_time_in_minutes = var.bake_time_in_minutes

    dynamic "canary_configuration" {
      for_each = local.strategy == "CANARY" ? [1] : []
      content {
        canary_percent              = var.canary_percent
        canary_bake_time_in_minutes = var.canary_bake_time_in_minutes
      }
    }

    # One pause before every production traffic shift: in CANARY that is
    # before the canary step and before the rest (two approvals); in
    # BLUE_GREEN it is once, before the cutover.
    dynamic "lifecycle_hook" {
      for_each = var.require_approval ? [1] : []
      content {
        target_type      = "PAUSE"
        lifecycle_stages = ["PRE_PRODUCTION_TRAFFIC_SHIFT"]
        timeout_configuration {
          timeout_in_minutes = var.approval_timeout_in_minutes
          action             = var.approval_timeout_action
        }
      }
    }
  }

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.blue.arn
    container_name   = "app"
    container_port   = var.container_port

    advanced_configuration {
      alternate_target_group_arn = aws_lb_target_group.green.arn
      production_listener_rule   = aws_lb_listener_rule.production.arn
      test_listener_rule         = aws_lb_listener_rule.dark.arn
      role_arn                   = aws_iam_role.infrastructure.arn
    }
  }

  # Deployments run from the pipeline (new task definition revision), not
  # from Terraform: a Terraform-triggered deployment does not alternate the
  # target groups (hashicorp/terraform-provider-aws#45678).
  lifecycle {
    ignore_changes = [task_definition, load_balancer]
  }

  depends_on = [
    aws_iam_role_policy_attachment.infrastructure,
    aws_lb_listener_rule.production,
    aws_lb_listener_rule.dark,
  ]

  tags = var.tags
}
