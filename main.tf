terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
  required_version = ">= 1.5.0"
}

provider "aws" {
  region  = "us-east-1" # cambia según necesites
  profile = "raxxo"
}


# Security Group (permitir SSH y MicroK8s API)
resource "aws_security_group" "microk8s_sg" {
  ingress {
    description = "ArgoCD NodePort"
    from_port   = 30080
    to_port     = 30080
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  name        = "microk8s-sg"
  description = "Allow SSH and Kubernetes API"
  vpc_id      = "vpc-0f162a65890522d02"

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "Kubernetes API"
    from_port   = 16443
    to_port     = 16443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# EC2 con Ubuntu
resource "aws_instance" "microk8s" {
  associate_public_ip_address = true
  ami           = "ami-04b70fa74e45c3917" # Ubuntu 22.04 LTS en us-east-1
  instance_type = "t3.micro"
  key_name      = "MiClaveSSH"
  vpc_security_group_ids = ["sg-0167ef23163952e29"]
  subnet_id     = "subnet-025bfeebae5a3320e"

  user_data = <<-EOF
              #!/bin/bash
              set -eux

              # Actualizar paquetes
              apt-get update -y
              apt-get upgrade -y

              # Instalar MicroK8s
              snap install microk8s --classic
              microk8s status --wait-ready
              microk8s enable dns storage ingress
              usermod -aG microk8s ubuntu
              echo "alias kubectl='microk8s kubectl'" >> /home/ubuntu/.bashrc

              # Instalar kubectl CLI
              curl -LO https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl
              install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl
              rm kubectl

              # Crear namespace para ArgoCD
              microk8s kubectl create namespace argocd || true

              # Instalar ArgoCD manifiestos oficiales
              microk8s kubectl apply -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml

              # Exponer el servicio de ArgoCD por NodePort
              microk8s kubectl patch svc argocd-server -n argocd -p '{
                "spec": {
                  "type": "NodePort",
                  "ports": [
                    {
                      "name": "https",
                      "nodePort": 30080,
                      "port": 443,
                      "protocol": "TCP",
                      "targetPort": 8080
                    }
                  ]
                }
              }'

              # Esperar a que los pods de ArgoCD estén listos
              microk8s kubectl wait --for=condition=Available deployment --all -n argocd --timeout=600s || true

              # Guardar contraseña inicial de admin en /home/ubuntu/argocd_admin_pass.txt
              microk8s kubectl -n argocd get secret argocd-initial-admin-secret \
                -o jsonpath="{.data.password}" | base64 -d > /home/ubuntu/argocd_admin_pass.txt
              chown ubuntu:ubuntu /home/ubuntu/argocd_admin_pass.txt
              EOF


  tags = {
    Name = "Ubuntu-MicroK8s"
  }
}

output "public_ip" {
  value = aws_instance.microk8s.public_ip
}
