#terraform infrastructure for CourseReady
#adapted from CAD_deployment-main main.tf

terraform {
  required_version = ">= 1.10, < 2.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  #store terraform state in a private S3 bucket
  backend "s3" {
    key          = "courseready/demo/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}

#configure the AWS provider
provider "aws" {
  region = var.region
}

#retrieve the Ubuntu machine image
data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

#create security group for CourseReady
resource "aws_security_group" "web" {
  name_prefix = "courseready-"
  description = "CourseReady demo access"

  #allow HTTPS access from the configured IP address
  ingress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["${var.demo_ip}/32"]
  }

  #allow outbound connections
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

#create the EC2 instance
resource "aws_instance" "app" {
  ami                         = data.aws_ssm_parameter.ubuntu.value
  instance_type               = "t3.small"
  associate_public_ip_address = true
  vpc_security_group_ids      = [aws_security_group.web.id]
  user_data_replace_on_change = true

  #run the application installation script
  user_data = templatefile("${path.module}/user_data.tpl", {
    frontend_sha = var.frontend_sha
    backend_sha  = var.backend_sha
  })

  metadata_options {
    http_tokens = "required"
  }

  #configure encrypted storage
  root_block_device {
    encrypted             = true
    volume_size           = 16
    volume_type           = "gp3"
    delete_on_termination = true
  }

  tags = {
    Name = "CourseReady-demo"
  }

  lifecycle {
    ignore_changes = [ami]
  }
}

#display the deployed application URL
output "url" {
  value = "https://${aws_instance.app.public_ip}"
}

#display the EC2 instance ID
output "instance_id" {
  value = aws_instance.app.id
}