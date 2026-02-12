variable "location" {
    description = "Azure region for all resources"
    default = "westus2"
}

variable "environment" {
    description = "Deployment environment (dev/test/prod)"
    default = "dev"
}