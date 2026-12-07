# =============================================================================
# EFT ADY1103 - AndysMotors frente al incidente INC-2026-1114
# Infraestructura base: una EC2 t3.medium con el entorno del caso y el stack
# de monitoreo (Prometheus, node_exporter y Grafana), más su firewall.
# =============================================================================

terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"

  # Taxonomía FinOps de la EP4: TODOS los recursos que cree este Terraform
  # nacen con estas etiquetas, así ninguno queda sin dueño.
  default_tags {
    tags = {
      Entorno        = "Laboratorio"
      Responsable    = "jose.yovera"
      CentroDeCostos = "TI-Observabilidad"
      Proyecto       = "AndysMotors"
      Plataforma     = "Transversal"
      Evaluacion     = "EFT"
    }
  }
}

# Variables que se definen en terraform.tfvars (ese archivo NO se sube a GitHub)
variable "mi_ip" {
  description = "Tu IP pública con /32, para abrir Grafana y Prometheus solo a ti"
  type        = string
}

variable "email_alertas" {
  description = "Correo que recibirá las alertas de soporte por SNS"
  type        = string
}

# Imagen más reciente de Amazon Linux 2023
data "aws_ami" "amazon_linux" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
}

# -----------------------------------------------------------------------------
# Firewall: lo público queda abierto a todos; lo de monitoreo, solo a tu IP
# -----------------------------------------------------------------------------
resource "aws_security_group" "eft" {
  name        = "andysmotors-eft-sg"
  description = "EFT - AndysMotors y stack de observabilidad"

  ingress {
    description = "SSH (EC2 Instance Connect necesita 0.0.0.0/0)"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "Sitio web de AndysMotors (HAProxy)"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "Grafana, solo mi IP"
    from_port   = 3000
    to_port     = 3000
    protocol    = "tcp"
    cidr_blocks = [var.mi_ip]
  }

  ingress {
    description = "Prometheus, solo mi IP"
    from_port   = 9090
    to_port     = 9090
    protocol    = "tcp"
    cidr_blocks = [var.mi_ip]
  }

  ingress {
    description = "Estado de HAProxy, solo mi IP"
    from_port   = 8404
    to_port     = 8404
    protocol    = "tcp"
    cidr_blocks = [var.mi_ip]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# -----------------------------------------------------------------------------
# La instancia: t3.medium (4 GB) porque corren 11 contenedores
# -----------------------------------------------------------------------------
resource "aws_instance" "eft" {
  ami                    = data.aws_ami.amazon_linux.id
  instance_type          = "t3.medium"
  key_name               = "vockey"
  iam_instance_profile   = "LabInstanceProfile" # permiso para el CloudWatch Agent
  vpc_security_group_ids = [aws_security_group.eft.id]

  root_block_device {
    volume_size = 20
    volume_type = "gp3"

    # El disco no hereda las etiquetas por defecto: se las ponemos a mano.
    # En la EP4 el disco fue el gasto más silencioso ("EC2-Otros").
    tags = {
      Name           = "AndysMotors-EFT-disco"
      Entorno        = "Laboratorio"
      Responsable    = "jose.yovera"
      CentroDeCostos = "TI-Observabilidad"
      Proyecto       = "AndysMotors"
      Plataforma     = "Transversal"
      Evaluacion     = "EFT"
    }
  }

  # Al arrancar instala Docker, Compose, Git y el CloudWatch Agent, y deja
  # levantado el entorno del caso del docente (las 6 plataformas).
  user_data = <<-EOF
    #!/bin/bash
    set -e
    dnf install -y docker git amazon-cloudwatch-agent
    systemctl enable --now docker
    usermod -aG docker ec2-user
    mkdir -p /usr/local/lib/docker/cli-plugins
    curl -fsSL https://github.com/docker/compose/releases/download/v2.29.7/docker-compose-linux-x86_64 \
      -o /usr/local/lib/docker/cli-plugins/docker-compose
    chmod +x /usr/local/lib/docker/cli-plugins/docker-compose

    # Entorno del caso
    cd /home/ec2-user
    git clone https://github.com/asanchezo-duoc/ADY1103-Activities.git
    cd ADY1103-Activities/Casos/AndysMotors/demo
    cp .env.example .env
    sed -i 's/^ANDYS_ADMIN_TOKEN=.*/ANDYS_ADMIN_TOKEN=andys-lab/' .env
    sed -i 's/^DB_PASSWORD=.*/DB_PASSWORD=Andys.Lab_2026/' .env
    docker build -t andys-motors:local ./app
    docker compose --profile todo up -d
    chown -R ec2-user:ec2-user /home/ec2-user/ADY1103-Activities
  EOF

  # No reemplazar la EC2 si sale una AMI nueva o cambia el script de arranque
  lifecycle {
    ignore_changes = [ami, user_data]
  }

  tags = {
    Name = "AndysMotors-EFT"
  }
}

output "ip_publica" {
  value = aws_instance.eft.public_ip
}

output "grafana" {
  value = "http://${aws_instance.eft.public_ip}:3000"
}

output "prometheus" {
  value = "http://${aws_instance.eft.public_ip}:9090"
}
