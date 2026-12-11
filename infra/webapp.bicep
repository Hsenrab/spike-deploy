targetScope = 'resourceGroup'

param appName string
param location string
param planResourceId string
param postgresServerName string
param databaseName string

resource webApp 'Microsoft.Web/sites@2023-12-01' = {
  name: appName
  location: location
  kind: 'app,linux'
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    serverFarmId: planResourceId
    httpsOnly: true
    siteConfig: {
      alwaysOn: true
      linuxFxVersion: 'PYTHON|3.13'
      appCommandLine: 'python manage.py migrate --noinput && gunicorn config.wsgi:application --bind=0.0.0.0:8000'
      appSettings: [
        {
          name: 'DB_HOST'
          value: '${postgresServerName}.postgres.database.azure.com'
        }
        {
          name: 'DB_NAME'
          value: databaseName
        }
        {
          name: 'DB_USER'
          value: appName
        }
        {
          name: 'ALLOWED_HOSTS'
          value: '${appName}.azurewebsites.net'
        }
        {
          name: 'SCM_DO_BUILD_DURING_DEPLOYMENT'
          value: 'true'
        }
        {
          name: 'ENABLE_ORYX_BUILD'
          value: 'true'
        }
        {
          name: 'DISABLE_COLLECTSTATIC'
          value: 'true'
        }
      ]
    }
  }
  tags: {
    app: appName
  }
}

output name string = webApp.name
output principalId string = webApp.identity.principalId
output url string = 'https://${webApp.properties.defaultHostName}'
output possibleOutboundIpAddresses string = webApp.properties.possibleOutboundIpAddresses
