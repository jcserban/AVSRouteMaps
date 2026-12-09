moved {
  from = azurerm_virtual_network_gateway_connection.onprem_to_eastus2
  to   = azurerm_virtual_network_gateway_connection.circuit_to_onprem["a"]
}

moved {
  from = azurerm_virtual_network_gateway_connection.onprem_to_centralus
  to   = azurerm_virtual_network_gateway_connection.circuit_to_onprem["b"]
}

moved {
  from = azurerm_local_network_gateway.regional_vpn["eastus2.0"]
  to   = azurerm_local_network_gateway.circuit["a.0"]
}

moved {
  from = azurerm_local_network_gateway.regional_vpn["eastus2.1"]
  to   = azurerm_local_network_gateway.circuit["a.1"]
}

moved {
  from = azurerm_local_network_gateway.regional_vpn["centralus.0"]
  to   = azurerm_local_network_gateway.circuit["b.0"]
}

moved {
  from = azurerm_local_network_gateway.regional_vpn["centralus.1"]
  to   = azurerm_local_network_gateway.circuit["b.1"]
}

moved {
  from = azurerm_virtual_network_gateway_connection.additional_to_regional["eastus2.0"]
  to   = azurerm_virtual_network_gateway_connection.onprem_to_circuit["a.0"]
}

moved {
  from = azurerm_virtual_network_gateway_connection.additional_to_regional["eastus2.1"]
  to   = azurerm_virtual_network_gateway_connection.onprem_to_circuit["a.1"]
}

moved {
  from = azurerm_virtual_network_gateway_connection.additional_to_regional["centralus.0"]
  to   = azurerm_virtual_network_gateway_connection.onprem_to_circuit["b.0"]
}

moved {
  from = azurerm_virtual_network_gateway_connection.additional_to_regional["centralus.1"]
  to   = azurerm_virtual_network_gateway_connection.onprem_to_circuit["b.1"]
}
