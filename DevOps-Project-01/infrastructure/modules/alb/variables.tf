# ALB Module

variable "name_prefix" {
  description = "Naming prefix for all resources: <project>-<environment>"
  type        = string
}

variable "tags" {
  description = "Tags applied to every resource in this module"
  type        = map(string)
  default     = {}
}

variable "vpc_id" {
  description = "VPC ID"
  type        = string
}

variable "public_subnets" {
  description = "List of public subnet IDs"
  type        = list(string)
}

variable "security_group_ids" {
  description = "Security group IDs for the ALB (from the security module)"
  type        = list(string)
}
