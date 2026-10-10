resource "azurerm_storage_account" "sa" {
  name = var.name
  location = var.location
  resource_group_name = var.rsg
  account_tier = "Standard"
  account_replication_type = "LRS"
}

resource "azurerm_storage_container" "container" {
  name = var.container
  storage_account_id = azurerm_storage_account.sa.id
  container_access_type = "Private"
}