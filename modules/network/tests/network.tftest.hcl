mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = { names = ["us-east-1a", "us-east-1b", "us-east-1c"] }
  }
}

variables {
  name = "demo"
}

run "two_public_subnets_in_different_zones" {
  command = plan

  assert {
    condition     = length(aws_subnet.public) == 2
    error_message = "the lab needs two public subnets (the load balancer requires two zones)"
  }
  assert {
    condition     = aws_subnet.public[0].availability_zone != aws_subnet.public[1].availability_zone
    error_message = "the subnets must be in different Availability Zones"
  }
  assert {
    condition     = alltrue([for s in aws_subnet.public : s.map_public_ip_on_launch])
    error_message = "instances get a public IP so the lab needs no NAT gateway"
  }
}
