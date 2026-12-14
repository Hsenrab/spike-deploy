# spike-deploy
Throwaway spike: deploy and restore on Azure - delete when done

## Prerequisites

For setup and restore testing from PowerShell on Windows:

- [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli-windows), signed in to the intended subscription.
- PostgreSQL 17 **Command Line Tools** (`psql`), available on PATH. A local PostgreSQL server is not required.

Launch the PostgreSQL installer:

```powershell
winget install --id PostgreSQL.PostgreSQL.17 --exact --source winget --interactive
```

Select **Command Line Tools** in the installer. After installation, add the tools to PATH (adjust the directory if needed) and verify:

```powershell
$env:Path = "C:\Program Files\PostgreSQL\17\bin;$env:Path"
Get-Command az, psql -ErrorAction Stop
psql --version
```

The PATH change above applies only to the current session; add the directory to your Windows user PATH for future sessions.

Follow [the runbook](RUNBOOK.md) for setup, deployment, restore testing, and cleanup.
