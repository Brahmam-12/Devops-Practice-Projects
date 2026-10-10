resource "azuread_application" "app_registrtion" {
  display_name = var.app_name
}

resource "azuread_application_password" "password" {
  application_id = azuread_application.app_registrtion.id
}

resource "azuread_service_principal" "sp" {
  client_id = azuread_application.app_registrtion.client_id
}

resource "azurerm_role_assignment" "name" {
  scope = "/subscriptions/${var.subscription_id}"
  role_definition_name = "Contributor"
  principal_id = azuread_service_principal.sp.object_id
}

resource "azuredevops_serviceendpoint_azurerm" "service_conn" {
    project_id = var.project_id
    azurerm_spn_tenantid = var.tenant_id
    azurerm_subscription_id = var.subscription_id
    azurerm_subscription_name = var.subscription_name
    credentials {
      serviceprincipalid = azuread_service_principal.sp.client_id
      serviceprincipalkey = azuread_application_password.password.value
    }
    service_endpoint_name = var.service_name
}