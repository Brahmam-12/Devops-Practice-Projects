resource "azurerm_kubernetes_cluster" "aks" {
  name = var.name
  location = var.location
  resource_group_name = var.rsg
  dns_prefix = var.dns_prefix
  default_node_pool {
    node_count = var.node_count
    name = var.node_name
    vm_size = var.vm_size
  }
  node_provisioning_profile {
    mode = "Manual"
  }
  identity {
    type = "SystemAssigned"
  }
}

resource "azurerm_role_assignment" "acr_pull" {
  principal_id = azurerm_kubernetes_cluster.aks.kubelet_cluster[0].object_id
  scope = var.acr_id
  role_definition_name = "AcrPull"
}