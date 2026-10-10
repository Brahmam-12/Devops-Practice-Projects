variable "web_app_name" {
  type = string
}
variable "sku" {
  type = string
}
variable "location" {
  type = string
}
variable "rsg" {
  type = string
}
variable "service_plan_name" {
  type = string
}
variable "os_type" {
  type = string
  default = "Linux"
}