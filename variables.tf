#terraform deployment variables
#adapted from CAD_deployment-main variables.tf

variable "region" {
  description = "AWS deployment region"
  type        = string
  default     = "us-east-1"
}

variable "demo_ip" {
  description = "Public IPv4 address used to access CourseReady"
  type        = string

  validation {
    condition     = can(cidrnetmask("${var.demo_ip}/32"))
    error_message = "Use a single IPv4 address."
  }
}

variable "frontend_sha" {
  description = "Frontend GitHub commit"
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{40}$", var.frontend_sha))
    error_message = "Use a full frontend commit SHA."
  }
}

variable "backend_sha" {
  description = "Backend GitHub commit"
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{40}$", var.backend_sha))
    error_message = "Use a full backend commit SHA."
  }
}