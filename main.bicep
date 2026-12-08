param location string = resourceGroup().location

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: 'vnet-p15'
  location: location
  properties: {
    addressSpace: {
      addressPrefixes: [
        '10.15.0.0/16'
      ]
    }
    subnets: [
      {
        name: 'web'
        properties: {
          addressPrefix: '10.15.1.0/24'
        }
      }
    ]
  }
}

resource publicIp 'Microsoft.Network/publicIPAddresses@2024-05-01' = {
  name: 'pip-p15-web'
  location: location
  sku: {
    name: 'Standard'
  }
  properties: {
    publicIPAllocationMethod: 'Static'
  }
}

var lbName = 'lb-p15-web'
var lbId = resourceId('Microsoft.Network/loadBalancers', lbName)

resource lb 'Microsoft.Network/loadBalancers@2024-05-01' = {
  name: lbName
  location: location
  sku: {
    name: 'Standard'
  }
  properties: {
    frontendIPConfigurations: [
      {
        name: 'public-frontend'
        properties: {
          publicIPAddress: {
            id: publicIp.id
          }
        }
      }
    ]
    backendAddressPools: [
      {
        name: 'web-servers'
      }
    ]
    probes: [
      {
        name: 'check-nginx'
        properties: {
          protocol: 'Http'
          port: 80
          requestPath: '/'
          intervalInSeconds: 5
          numberOfProbes: 2
        }
      }
    ]
    loadBalancingRules: [
      {
        name: 'forward-http'
        properties: {
          protocol: 'Tcp'
          frontendPort: 80
          backendPort: 80
          frontendIPConfiguration: {
            id: '${lbId}/frontendIPConfigurations/public-frontend'
          }
          backendAddressPool: {
            id: '${lbId}/backendAddressPools/web-servers'
          }
          probe: {
            id: '${lbId}/probes/check-nginx'
          }
        }
      }
    ]
  }
}

resource webNsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: 'nsg-p15-web'
  location: location
  properties: {
    securityRules: [
      {
        name: 'allow-http'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: 'Internet'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '80'
        }
      }
    ]
  }
}

var serverNames = [
  'web01'
  'web02'
]

resource webNics 'Microsoft.Network/networkInterfaces@2024-05-01' = [for serverName in serverNames: {
  name: 'nic-p15-${serverName}'
  location: location
  properties: {
    networkSecurityGroup: {
      id: webNsg.id
    }
    ipConfigurations: [
      {
        name: 'internal'
        properties: {
          privateIPAllocationMethod: 'Dynamic'
          subnet: {
            id: '${vnet.id}/subnets/web'
          }
          loadBalancerBackendAddressPools: [
            {
              id: '${lb.id}/backendAddressPools/web-servers'
            }
          ]
        }
      }
    ]
  }
}]

@description('SSH public key for the lab administrator')
param sshPublicKey string

param vmSize string = 'Standard_D2s_v6'

var cloudInit = '''
#cloud-config
packages:
  - nginx
runcmd:
  - hostname > /var/www/html/index.html
  - systemctl enable --now nginx
'''

resource webVms 'Microsoft.Compute/virtualMachines@2024-11-01' = [for (serverName, i) in serverNames: {
  name: serverName
  location: location
  properties: {
    hardwareProfile: {
      vmSize: vmSize
    }
    securityProfile: {
      securityType: 'TrustedLaunch'
      uefiSettings: {
        secureBootEnabled: true
        vTpmEnabled: true
      }
    }
    osProfile: {
      computerName: serverName
      adminUsername: 'azureuser'
      customData: base64(cloudInit)
      linuxConfiguration: {
        disablePasswordAuthentication: true
        ssh: {
          publicKeys: [
            {
              path: '/home/azureuser/.ssh/authorized_keys'
              keyData: sshPublicKey
            }
          ]
        }
      }
    }
    storageProfile: {
      imageReference: {
        publisher: 'Canonical'
        offer: '0001-com-ubuntu-server-jammy'
        sku: '22_04-lts-gen2'
        version: 'latest'
      }
      osDisk: {
        createOption: 'FromImage'
        managedDisk: {
          storageAccountType: 'StandardSSD_LRS'
        }
      }
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: webNics[i].id
        }
      ]
    }
  }
}]

output loadBalancerIp string = publicIp.properties.ipAddress
