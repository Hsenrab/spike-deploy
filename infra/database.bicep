targetScope = 'resourceGroup'

param postgresServerName string
param databaseName string
param appName string
param appOutboundIpAddresses array

resource postgres 'Microsoft.DBforPostgreSQL/flexibleServers@2024-08-01' existing = {
  name: postgresServerName
}

resource database 'Microsoft.DBforPostgreSQL/flexibleServers/databases@2024-08-01' = {
  parent: postgres
  name: databaseName
  properties: {
    charset: 'UTF8'
    collation: 'en_US.utf8'
  }
}

resource appFirewallRules 'Microsoft.DBforPostgreSQL/flexibleServers/firewallRules@2024-08-01' = [for (address, index) in appOutboundIpAddresses: {
  parent: postgres
  name: '${appName}-${index}'
  properties: {
    startIpAddress: address
    endIpAddress: address
  }
}]

output name string = database.name
