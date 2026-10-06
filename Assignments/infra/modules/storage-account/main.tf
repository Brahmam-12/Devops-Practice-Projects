resource "azurerm_storage_account" "sa" {
  name = var.name
  location = var.location
  resource_group_name = var.rsg
  account_tier = "Standard"
  account_replication_type = "LRS"
}