resource "azurerm_container_registry" "acr" {
  name = var.acr_name
  location = var.location
  resource_group_name = var.rsg
  sku = "Standard"
  admin_enabled = var.admin_enabled
}