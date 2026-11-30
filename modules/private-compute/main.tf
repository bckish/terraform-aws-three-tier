terraform {
  required_providers { aws = { source = "hashicorp/aws" } }
}
variable "name" { type = string }
variable "environment" { type = string }
variable "vpc_id" { type = string }
variable "vpc_cidr" { type = string }
variable "web_subnet_ids" { type = list(string) }
variable "app_subnet_ids" { type = list(string) }
variable "ami_id" { type = string }
variable "certificate_arn" { type = string }

locals {
  short_name = "${substr(var.name, 0, 20)}-${substr(sha256(var.name), 0, 6)}"
  capacity   = { dev = [1, 1, 1], qa = [1, 1, 2], prod = [2, 2, 3] }[var.environment]
}

resource "aws_security_group" "lb" {
  name        = "${var.name}-internal-lb"
  description = "Internal HTTPS listener"
  vpc_id      = var.vpc_id
}
resource "aws_security_group" "app" {
  name        = "${var.name}-private-app"
  description = "Application traffic only from internal load balancer"
  vpc_id      = var.vpc_id
}
resource "aws_vpc_security_group_ingress_rule" "https" {
  security_group_id = aws_security_group.lb.id
  cidr_ipv4         = var.vpc_cidr
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
}
resource "aws_vpc_security_group_ingress_rule" "app" {
  security_group_id            = aws_security_group.app.id
  referenced_security_group_id = aws_security_group.lb.id
  from_port                    = 8080
  to_port                      = 8080
  ip_protocol                  = "tcp"
}
resource "aws_vpc_security_group_egress_rule" "app" {
  security_group_id            = aws_security_group.lb.id
  referenced_security_group_id = aws_security_group.app.id
  from_port                    = 8080
  to_port                      = 8080
  ip_protocol                  = "tcp"
}

resource "aws_lb" "internal" {
  name               = "${local.short_name}-alb"
  internal           = true
  load_balancer_type = "application"
  security_groups    = [aws_security_group.lb.id]
  subnets            = var.web_subnet_ids
}
resource "aws_lb_target_group" "app" {
  name        = "${local.short_name}-tg"
  port        = 8080
  protocol    = "HTTP"
  target_type = "instance"
  vpc_id      = var.vpc_id
  health_check {
    path     = "/healthz"
    protocol = "HTTP"
    matcher  = "200"
  }
}
resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.internal.arn
  protocol          = "HTTPS"
  port              = 443
  certificate_arn   = var.certificate_arn
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
  lifecycle {
    precondition {
      condition     = var.certificate_arn != null
      error_message = "An approved regional ACM certificate is required for the internal HTTPS listener."
    }
  }
}

resource "aws_launch_template" "app" {
  name_prefix   = "${var.name}-app-"
  image_id      = var.ami_id
  instance_type = "t3.small"
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }
  network_interfaces {
    associate_public_ip_address = false
    security_groups             = [aws_security_group.app.id]
  }
  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      encrypted             = true
      volume_type           = "gp3"
      volume_size           = 20
      delete_on_termination = true
    }
  }
  lifecycle {
    precondition {
      condition     = var.ami_id != null
      error_message = "An approved pre-baked regional application AMI is required."
    }
  }
}
resource "aws_autoscaling_group" "app" {
  name                      = "${var.name}-app"
  min_size                  = local.capacity[0]
  desired_capacity          = local.capacity[1]
  max_size                  = local.capacity[2]
  vpc_zone_identifier       = var.app_subnet_ids
  target_group_arns         = [aws_lb_target_group.app.arn]
  health_check_type         = "ELB"
  health_check_grace_period = 120
  launch_template {
    id      = aws_launch_template.app.id
    version = "$Latest"
  }
}

output "controls" {
  value = {
    internal    = aws_lb.internal.internal
    protocol    = aws_lb_listener.https.protocol
    port        = aws_lb_listener.https.port
    client_cidr = aws_vpc_security_group_ingress_rule.https.cidr_ipv4
    app_port    = aws_vpc_security_group_ingress_rule.app.from_port
    imds        = one(aws_launch_template.app.metadata_options).http_tokens
    public_ip   = tostring(one(aws_launch_template.app.network_interfaces).associate_public_ip_address)
    encrypted   = one(one(aws_launch_template.app.block_device_mappings).ebs).encrypted
    health_path = one(aws_lb_target_group.app.health_check).path
    minimum     = aws_autoscaling_group.app.min_size
    desired     = aws_autoscaling_group.app.desired_capacity
    maximum     = aws_autoscaling_group.app.max_size
  }
}
