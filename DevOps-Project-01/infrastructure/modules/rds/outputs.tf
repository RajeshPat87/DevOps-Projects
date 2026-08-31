output "rds_instance_id" {
  description = "RDS instance ID"
  value       = aws_db_instance.main.id
}

output "rds_instance_endpoint" {
  description = "RDS instance endpoint"
  value       = aws_db_instance.main.endpoint
}

output "rds_instance_port" {
  description = "RDS instance port"
  value       = aws_db_instance.main.port
}

output "rds_instance_address" {
  description = "RDS hostname without the port"
  value       = aws_db_instance.main.address
}

output "rds_db_name" {
  description = "Initial database name"
  value       = aws_db_instance.main.db_name
}
