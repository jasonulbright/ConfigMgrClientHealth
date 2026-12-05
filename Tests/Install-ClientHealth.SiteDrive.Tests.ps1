# The drive step of the setup wizard and the import of the console module. The console can save one site code for two
# servers. The tests run with stand-ins for the module, drive and location commands. No ConfigMgr module is loaded.

BeforeAll {
    $script:Installer = Join-Path (Split-Path -Parent $PSScriptRoot) 'Deploy\Install-ClientHealth.ps1'
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:Installer, [ref]$null, [ref]$null)
    $script:Reference = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Enter-CMSiteDrive' }, $true).Extent.Text

    function script:Invoke-DriveStep {
        param([string]$DriveRoot, [string]$Server, [string]$Current = 'C', [switch]$NewFails, [switch]$NoSite)
        $shell = [powershell]::Create()
        try {
            [void]$shell.AddScript({
                    param($Function, $DriveRoot, $Server, $Current, $NewFails, $NoSite)
                    $global:Calls = New-Object System.Collections.Generic.List[string]
                    $global:Drive = if ($DriveRoot) { [pscustomobject]@{ Name = 'ZZQ'; Root = $DriveRoot } }
                    $global:Current = $Current
                    $global:NewFails = $NewFails
                    $global:NoSite = $NoSite
                    function global:Get-PSDrive { [CmdletBinding()] param($Name, $PSProvider) $global:Drive }
                    function global:Remove-PSDrive {
                        [CmdletBinding(SupportsShouldProcess)] param($Name, [switch]$Force)
                        $global:Calls.Add("remove $($global:Drive.Root)"); $global:Drive = $null
                    }
                    function global:New-PSDrive {
                        [CmdletBinding(SupportsShouldProcess)] param($Name, $PSProvider, $Root, $Scope)
                        if ($global:NewFails) { throw 'The server does not answer.' }
                        $global:Calls.Add("new $Root $Scope"); $global:Drive = [pscustomobject]@{ Name = $Name; Root = $Root }
                    }
                    function global:Set-Location { [CmdletBinding()] param([Parameter(Position = 0)]$Path) $global:Calls.Add("go $Path") }
                    function global:Get-Location { [pscustomobject]@{ Drive = [pscustomobject]@{ Name = $global:Current }; Path = "$($global:Current):\start" } }
                    function global:Get-CMSite { [CmdletBinding()] param($SiteCode) if (-not $global:NoSite) { $SiteCode } }
                    function global:Write-Host { param([Parameter(Position = 0)]$Object) $global:Calls.Add("say $Object") }
                    $ErrorActionPreference = 'Continue'
                    . ([scriptblock]::Create($Function))
                    try { Enter-CMSiteDrive -SiteCode 'ZZQ' -Server $Server; $failure = '' }
                    catch { $failure = $_.Exception.Message }
                    [pscustomobject]@{ Failure = $failure; Calls = @($global:Calls) }
                }).AddArgument($script:Reference).AddArgument($DriveRoot).AddArgument($Server).AddArgument($Current).AddArgument([bool]$NewFails).AddArgument([bool]$NoSite)
            return @($shell.Invoke())[0]
        }
        finally { $shell.Dispose() }
    }
}

Describe 'The drive step' {
    It 'makes the drive for the server when there is none' {
        $r = Invoke-DriveStep -Server 'newcm'
        $r.Failure | Should -BeNullOrEmpty
        $r.Calls | Should -Be @('new newcm Global', 'go ZZQ:\', 'say Site ZZQ on newcm.')
    }

    It 'keeps a drive that names the server' {
        $r = Invoke-DriveStep -DriveRoot 'NEWCM.contoso.com' -Server 'newcm.CONTOSO.com.'
        $r.Failure | Should -BeNullOrEmpty
        @($r.Calls -match '^(new|remove) ') | Should -BeNullOrEmpty
    }

    It 'replaces the drive <Root> when the wizard was started for <Server>' -ForEach @(
        @{ Root = 'oldcm'; Server = 'newcm' }
        @{ Root = 'newcm'; Server = 'newcm.contoso.com' }
        @{ Root = 'newcm.contoso.com'; Server = 'newcm' }
        @{ Root = 'newcm.fabrikam.com'; Server = 'newcm.contoso.com' }
    ) {
        $r = Invoke-DriveStep -DriveRoot $Root -Server $Server
        $r.Failure | Should -BeNullOrEmpty
        $r.Calls[0] | Should -Be "remove $Root"
        $r.Calls[1] | Should -Be "new $Server Global"
        $r.Calls[-1] | Should -Be "say Site ZZQ on $Server."
    }

    It 'leaves the drive before it removes it' {
        $r = Invoke-DriveStep -DriveRoot 'oldcm' -Server 'newcm' -Current 'ZZQ'
        $r.Calls[0] | Should -Be "go $env:SystemRoot"
        $r.Calls[1] | Should -Be 'remove oldcm'
    }

    It 'stops when the server cannot be reached, and does not keep the other drive' {
        $r = Invoke-DriveStep -DriveRoot 'oldcm' -Server 'newcm' -NewFails
        $r.Failure | Should -BeLike 'Cannot use site ZZQ on newcm. Nothing was changed.*does not answer*'
        $r.Calls | Should -Be @('remove oldcm', 'go C:\start')
    }

    It 'stops and goes back when the server returns no site' {
        $r = Invoke-DriveStep -Server 'newcm' -NoSite
        $r.Failure | Should -BeLike 'Cannot use site ZZQ on newcm. Nothing was changed.*'
        $r.Calls[-1] | Should -Be 'go C:\start'
    }
}

Describe 'New-MECMObjects and the import of the console module' {
    BeforeAll {
        . $script:Installer
        # Answers as the console module does for a second saved connection of one site: an error of the import command.
        function Import-Module {
            [CmdletBinding()]
            param([Parameter(Position = 0)]$Name)
            $fault = New-Object System.InvalidOperationException("A drive with the name 'TST' already exists.")
            $PSCmdlet.WriteError((New-Object System.Management.Automation.ErrorRecord($fault, 'DriveAlreadyExists', 'ResourceExists', $null)))
        }
        $script:SavedAdminUiPath = $env:SMS_ADMIN_UI_PATH
        $env:SMS_ADMIN_UI_PATH = Join-Path $TestDrive 'AdminConsole\bin\i386'
        $script:Arguments = @{ SiteCode = 'TST'; SiteServer = 'newcm'; SourcePath = '\\newcm\share'; TargetCollection = 'Pilot'; DetectionScript = 'd'; RemediationScript = 'r' }
    }
    AfterAll { $env:SMS_ADMIN_UI_PATH = $script:SavedAdminUiPath }
    BeforeEach {
        Mock Test-Path { $true }
        Mock Enter-CMSiteDrive { throw 'reached the drive step' }
    }

    It 'goes on to the drive step when the cmdlets are there' {
        Mock Get-Command { 'loaded' } -ParameterFilter { $Name -eq 'Get-CMSite' }
        { New-MECMObjects @script:Arguments } | Should -Throw '*reached the drive step*'
        Should -Invoke Enter-CMSiteDrive -Times 1 -Exactly -ParameterFilter { $SiteCode -eq 'TST' -and $Server -eq 'newcm' }
    }

    It 'stops with the import error when the import gives no cmdlets' {
        Mock Get-Command { } -ParameterFilter { $Name -eq 'Get-CMSite' }
        { New-MECMObjects @script:Arguments } | Should -Throw '*did not load*already exists*'
        Should -Invoke Enter-CMSiteDrive -Times 0
    }
}
