# Root outputs — the contract between `terraform apply` and everything that runs
# after it (manual steps, app deployment, smoke tests, CI jobs).
#
# Nothing downstream should ever copy a resource ID by hand:
#   eval "$(./scripts/tf-env.sh)"      # exports TF_* variables from these outputs
#   terraform output -raw rds_jdbc_url

output "name_prefix" {
  description = "Naming prefix every resource in this stack shares"
  value       = local.name_prefix
}

output "project_name" {
  description = "Project segment of the naming standard"
  value       = var.project_name
}

output "environment" {
  description = "Environment segment of the naming standard"
  value       = var.environment
}

# ---------------------------------------------------------------- networking

output "vpc_id" {
  description = "VPC hosting the stack"
  value       = module.vpc.vpc_id
}

output "public_subnet_ids" {
  description = "Public subnet IDs (load balancer tier)"
  value       = module.vpc.public_subnet_ids
}

output "private_subnet_ids" {
  description = "Private subnet IDs (application and data tiers)"
  value       = module.vpc.private_subnet_ids
}

output "alb_security_group_id" {
  description = "Security group attached to the load balancer"
  value       = module.security.alb_security_group_id
}

output "app_security_group_id" {
  description = "Security group attached to application instances"
  value       = module.security.app_security_group_id
}

output "db_security_group_id" {
  description = "Security group attached to the database"
  value       = module.security.db_security_group_id
}

# ------------------------------------------------------------ load balancing

output "alb_dns_name" {
  description = "Load balancer DNS name"
  value       = module.alb.alb_dns_name
}

output "alb_url" {
  description = "Base URL for the application (Floci serves the ALB on the edge port)"
  value       = "http://${module.alb.alb_dns_name}:${var.alb_port}"
}

output "target_group_arn" {
  description = "Target group the application tier registers with"
  value       = module.alb.target_group_arn
}

# -------------------------------------------------------------------- compute

output "asg_name" {
  description = "Auto Scaling Group name"
  value       = module.asg.asg_name
}

output "launch_template_id" {
  description = "Launch template backing the Auto Scaling Group"
  value       = module.asg.launch_template_id
}

# ----------------------------------------------------------------- data tier

output "rds_instance_id" {
  description = "RDS instance identifier"
  value       = module.rds.rds_instance_id
}

output "rds_host" {
  description = "RDS hostname — assigned per instance, never hardcode it"
  value       = module.rds.rds_instance_address
}

output "rds_port" {
  description = "RDS port — Floci assigns a per-instance port, AWS uses 3306"
  value       = module.rds.rds_instance_port
}

output "rds_db_name" {
  description = "Initial database name"
  value       = module.rds.rds_db_name
}

output "rds_jdbc_url" {
  description = "JDBC URL for the application's spring.datasource.url"
  value       = "jdbc:mysql://${module.rds.rds_instance_address}:${module.rds.rds_instance_port}/${var.db_name}"
}

# ----------------------------------------------------------------- observability

output "application_log_group" {
  description = "CloudWatch log group for application logs"
  value       = module.monitoring.application_log_group
}
