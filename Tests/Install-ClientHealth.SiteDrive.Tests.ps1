# The drive step of the setup wizard and the import of the console module. The console can save one site code for two
# servers. The tests run with stand-ins for the module, drive and location commands. No ConfigMgr module is loaded.

BeforeAll {
    $script:Installer = Join-Path (Split-Path -Parent $PSScriptRoot) 'Deploy\Install-ClientHealth.ps1'
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:Installer, [ref]$null, [ref]$null)
    $script:Reference = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Enter-CMSiteDrive' }, $true).Extent.Text
    $script:ExitReference = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Exit-CMSiteDrive' }, $true).Extent.Text

    function script:Invoke-DriveStep {
        param([string]$DriveRoot, [string]$Server, [string]$Current = 'C', [string[]]$NewFailsFor = @(), [switch]$NoSite, [switch]$End)
        $shell = [powershell]::Create()
        try {
            [void]$shell.AddScript({
                    param($Functions, $DriveRoot, $Server, $Current, $NewFailsFor, $NoSite, $End)
                    $global:Calls = New-Object System.Collections.Generic.List[string]
                    $global:Drive = if ($DriveRoot) { [pscustomobject]@{ Name = 'ZZQ'; Root = $DriveRoot; Description = 'the console drive' } }
                    $global:Current = $Current
                    $global:NewFailsFor = @($NewFailsFor)
                    $global:NoSite = $NoSite
                    function global:Get-PSDrive { [CmdletBinding()] param($Name, $PSProvider) $global:Drive }
                    function global:Remove-PSDrive {
                        [CmdletBinding(SupportsShouldProcess)] param($Name, [switch]$Force)
                        $global:Calls.Add("remove $($global:Drive.Root)"); $global:Drive = $null
                    }
                    function global:New-PSDrive {
                        [CmdletBinding(SupportsShouldProcess)] param($Name, $PSProvider, $Root, $Description, $Scope)
                        if ($global:NewFailsFor -contains $Root) { throw "The server $Root does not answer." }
                        $global:Calls.Add("new $Root $Scope"); $global:Drive = [pscustomobject]@{ Name = $Name; Root = $Root; Description = $Description }
                    }
                    function global:Set-Location {
                        [CmdletBinding()] param([Parameter(Position = 0)]$Path, $LiteralPath)
                        $target = if ($PSBoundParameters.ContainsKey('LiteralPath')) { [string]$LiteralPath } else { [string]$Path }
                        $global:Calls.Add($(if ($PSBoundParameters.ContainsKey('LiteralPath')) { "go $target" } else { "wildcard $target" }))
                        $global:Current = $target.Substring(0, $target.IndexOf(':'))
                    }
                    function global:Get-Location { [pscustomobject]@{ Drive = [pscustomobject]@{ Name = $global:Current }; Path = "$($global:Current):\start [1]" } }
                    function global:Get-CMSite { [CmdletBinding()] param($SiteCode) if (-not $global:NoSite) { $SiteCode } }
                    function global:Write-Host { param([Parameter(Position = 0)]$Object) $global:Calls.Add("say $Object") }
                    function global:Write-Warning { param([Parameter(Position = 0)]$Message) $global:Calls.Add("warn $Message") }
                    $ErrorActionPreference = 'Continue'
                    . ([scriptblock]::Create($Functions))
                    try { Enter-CMSiteDrive -SiteCode 'ZZQ' -Server $Server; $failure = '' }
                    catch { $failure = $_.Exception.Message }
                    if ($End -and -not $failure) { Exit-CMSiteDrive }
                    [pscustomobject]@{ Failure = $failure; Calls = @($global:Calls); Root = [string]$global:Drive.Root; Description = [string]$global:Drive.Description; Current = $global:Current }
                }).AddArgument($script:Reference + "`n" + $script:ExitReference).AddArgument($DriveRoot).AddArgument($Server).AddArgument($Current).AddArgument($NewFailsFor).AddArgument([bool]$NoSite).AddArgument([bool]$End)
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

    It 'keeps a drive that names the server, also at the end' {
        $r = Invoke-DriveStep -DriveRoot 'NEWCM.contoso.com' -Server 'newcm.CONTOSO.com.' -End
        $r.Failure | Should -BeNullOrEmpty
        @($r.Calls -match '^(new|remove|warn) ') | Should -BeNullOrEmpty
        $r.Root | Should -Be 'NEWCM.contoso.com'
    }

    It 'replaces the drive <Root> when the wizard was started for <Server>, and names both' -ForEach @(
        @{ Root = 'oldcm'; Server = 'newcm' }
        @{ Root = 'newcm'; Server = 'newcm.contoso.com' }
        @{ Root = 'newcm.contoso.com'; Server = 'newcm' }
        @{ Root = 'newcm.fabrikam.com'; Server = 'newcm.contoso.com' }
    ) {
        $r = Invoke-DriveStep -DriveRoot $Root -Server $Server
        $r.Failure | Should -BeNullOrEmpty
        $r.Calls | Should -Be @("remove $Root", "warn The drive ZZQ: names $Root. It names $Server until this script ends.", "new $Server Global", 'go ZZQ:\', "say Site ZZQ on $Server.")
    }

    It 'puts the replaced drive back at the end, with its description' {
        $r = Invoke-DriveStep -DriveRoot 'oldcm' -Server 'newcm' -End
        @($r.Calls | Select-Object -Last 4) | Should -Be @("go $env:SystemRoot", 'remove newcm', 'new oldcm Global', 'say The drive ZZQ: names oldcm again.')
        $r.Root | Should -Be 'oldcm'
        $r.Description | Should -Be 'the console drive'
    }

    It 'warns with both servers when the drive cannot be put back at the end' {
        $r = Invoke-DriveStep -DriveRoot 'oldcm' -Server 'newcm' -NewFailsFor 'oldcm' -End
        $r.Failure | Should -BeNullOrEmpty
        $r.Calls[-1] | Should -BeLike 'warn The drive ZZQ: named oldcm before this script used newcm. It was not restored.*does not answer*'
    }

    It 'leaves the drive before it removes it' {
        $r = Invoke-DriveStep -DriveRoot 'oldcm' -Server 'newcm' -Current 'ZZQ'
        $r.Calls[0] | Should -Be "go $env:SystemRoot"
        $r.Calls[1] | Should -Be 'remove oldcm'
    }

    It 'puts the other drive back when the server cannot be reached' {
        $r = Invoke-DriveStep -DriveRoot 'oldcm' -Server 'newcm' -NewFailsFor 'newcm'
        $r.Failure | Should -BeLike 'Cannot use site ZZQ on newcm. Nothing was changed. The server newcm does not answer.'
        @($r.Calls | Select-Object -Last 3) | Should -Be @('new oldcm Global', 'say The drive ZZQ: names oldcm again.', 'go C:\start [1]')
        $r.Root | Should -Be 'oldcm'
    }

    It 'goes back to the location on the site drive after it put the drive back' {
        $r = Invoke-DriveStep -DriveRoot 'oldcm' -Server 'newcm' -Current 'ZZQ' -NewFailsFor 'newcm'
        $r.Calls[-1] | Should -Be 'go ZZQ:\start [1]'
        $r.Root | Should -Be 'oldcm'
    }

    It 'puts the other drive back when the new server returns no site' {
        $r = Invoke-DriveStep -DriveRoot 'oldcm' -Server 'newcm' -NoSite
        $r.Failure | Should -BeLike 'Cannot use site ZZQ on newcm. Nothing was changed. The server returns no site ZZQ.'
        $r.Root | Should -Be 'oldcm'
        $r.Current | Should -Be 'C'
    }

    It 'says that the drive is not restored when both servers fail' {
        $r = Invoke-DriveStep -DriveRoot 'oldcm' -Server 'newcm' -Current 'ZZQ' -NewFailsFor 'newcm', 'oldcm'
        $r.Failure | Should -BeLike 'Cannot use site ZZQ on newcm. Nothing was changed in the site. The drive ZZQ: for oldcm is not restored in this PowerShell session.*'
        $r.Calls[-1] | Should -BeLike 'warn The drive ZZQ: named oldcm before this script used newcm.*'
        $r.Root | Should -BeNullOrEmpty
    }

    It 'removes the drive that it made when the server returns no site' {
        $r = Invoke-DriveStep -Server 'newcm' -NoSite
        $r.Failure | Should -BeLike 'Cannot use site ZZQ on newcm. Nothing was changed.*'
        $r.Calls | Should -Be @('new newcm Global', 'go ZZQ:\', "go $env:SystemRoot", 'remove newcm', 'go C:\start [1]')
    }

    It 'keeps the drive that was there when its own server returns no site' {
        $r = Invoke-DriveStep -DriveRoot 'newcm' -Server 'newcm' -NoSite
        @($r.Calls -match '^(new|remove) ') | Should -BeNullOrEmpty
        $r.Root | Should -Be 'newcm'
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

    It 'puts a replaced drive back after the site work, also when the work fails' {
        Mock Get-Command { 'loaded' } -ParameterFilter { $Name -eq 'Get-CMSite' }
        Mock Enter-CMSiteDrive { }
        Mock Exit-CMSiteDrive { }
        function Get-CMPackage { throw 'the site work fails' }
        { New-MECMObjects @script:Arguments } | Should -Throw '*the site work fails*'
        Should -Invoke Exit-CMSiteDrive -Times 1 -Exactly
    }

    It 'stops with the import error when the import gives no cmdlets' {
        Mock Get-Command { } -ParameterFilter { $Name -eq 'Get-CMSite' }
        { New-MECMObjects @script:Arguments } | Should -Throw '*did not load*already exists*'
        Should -Invoke Enter-CMSiteDrive -Times 0
    }
}
