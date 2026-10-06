resource "azurerm_service_plan" "service_plan" {
    name = var.service_plan_name
    location = var.location
    resource_group_name = var.rsg
    sku_name = var.sku
    os_type = var.os_type
}

resource "azurerm_linux_web_app" "web_app" {
  name = var.web_app_name
  location = var.location
  resource_group_name = var.rsg
  service_plan_id = azurerm_service_plan.service_plan.id
  site_config {
    always_on = false
  }
}