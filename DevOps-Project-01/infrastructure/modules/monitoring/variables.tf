# Monitoring Module

variable "name_prefix" {
  description = "Naming prefix for all resources: <project>-<environment>"
  type        = string
}

variable "tags" {
  description = "Tags applied to every resource in this module"
  type        = map(string)
  default     = {}
}

variable "rds_instance_id" {
  description = "RDS instance ID"
  type        = string
}

variable "asg_name" {
  description = "Auto Scaling Group name"
  type        = string
}
