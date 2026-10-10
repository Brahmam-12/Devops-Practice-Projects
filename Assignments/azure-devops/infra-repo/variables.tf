variable "rsg_name" {
  type = string
}
variable "location" {
  type = string
}
variable "acr" {
  type = string
}
variable "admin_enabled" {
  type = bool
}
variable "aks" {
  type = string
}
variable "node_count" {
  type = number
}
variable "node_name" {
  type = string
}
variable "vm_size_name" {
  type = string
}
variable "dns_prefix" {
  type = string
}
variable "web_app_name" {
  type = string
}
variable "sku" {
  type = string
}
variable "service_plan_name" {
  type = string
}
variable "os_type" {
  type = string
  default = "Linux"
}