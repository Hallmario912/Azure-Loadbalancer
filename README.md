# Azure Load Balancer failover and recovery

I deployed two NGINX servers behind one Azure Standard Load Balancer using Bicep. To test what happens when an application fails while its VM stays online, I stopped NGINX on `web01` and sent new HTTP requests to the same public IP. All 12 reached `web02`. After I restarted NGINX, both servers answered again.

## Architecture

Clients connected over HTTP to a static public IPv4 address. The `forward-http` rule forwarded TCP port 80 to port 80 on the `web-servers` backend pool. The pool contained the private network interfaces of `web01` and `web02` on subnet `web` (`10.15.1.0/24`) in `vnet-p15`. A network security group allowed inbound HTTP. Each VM used cloud-init to install NGINX and write its hostname to its home page.

The `check-nginx` probe requested `/` on port 80 every five seconds. Stopping NGINX made that application endpoint unavailable while leaving the VM running.

## Deployment and baseline

I deployed `main.bicep` to `rg-p15-load-balancer` in East US 2 using Azure CLI from local PowerShell. The deployment returned `Succeeded`.

![Successful Bicep deployment and assigned public IP](screenshots/01-deployment-succeeded.webp)

I used a separate `curl.exe` process for each request so each opened a fresh connection. The hostname in the response identified the backend that served it.

```powershell
$rg = 'rg-p15-load-balancer'
$url = "http://$((az network public-ip show -g $rg -n pip-p15-web --query ipAddress -o tsv))"
1..12 | ForEach-Object {
    $server = curl.exe --fail --silent --show-error --max-time 5 $url
    if ($LASTEXITCODE -eq 0) { "Request $_ to $url returned $server" }
}
```

![Baseline requests reaching both servers](screenshots/02-both-servers-responding.webp)

## Troubleshooting the failure test

My first Azure VM Run Command used nested quotes to stop NGINX and print the hostname. The Windows command wrapper returned a parsing error, and the traffic test was skipped. I retried with two separate script arguments and checked the service state directly.

![Windows command parsing error](screenshots/03-command-error.png)

```powershell
$rg = 'rg-p15-load-balancer'
az vm run-command invoke -g $rg -n web01 --command-id RunShellScript --scripts "systemctl stop nginx" "systemctl show nginx --property=ActiveState" --query "value[0].message" -o tsv
```

Once the output showed `ActiveState=inactive`, I repeated the 12-request test. Every request succeeded and returned `web02`.

![NGINX inactive on web01 and all requests reaching web02](screenshots/04-failover-to-web02.webp)

## Recovery

```powershell
az vm run-command invoke -g $rg -n web01 --command-id RunShellScript --scripts "systemctl start nginx" "systemctl show nginx --property=ActiveState" --query "value[0].message" -o tsv
```

NGINX reported `ActiveState=active`. I repeated the same test against the same IP. Seeing `web01` in the responses confirmed it was serving client traffic again.

| Test | Responses from web01 | Responses from web02 | Successful requests |
| --- | ---: | ---: | ---: |
| Baseline | 6 | 6 | 12/12 |
| NGINX stopped on web01 | 0 | 12 | 12/12 |
| NGINX restarted on web01 | 6 | 6 | 12/12 |

![Both servers responding again after recovery](screenshots/05-web01-recovered.webp)

## Cleanup

I deleted the lab resource group and verified its removal with `az group exists --name rg-p15-load-balancer`. The result was `false`.

![Resource group deletion and verification](screenshots/06-cleanup-verified.webp)
