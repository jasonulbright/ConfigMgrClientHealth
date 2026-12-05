# Pester tests for Install-ClientHealth.ps1 setup wizard
# Tests validate script structure, config generation, and function contracts
# without requiring MECM, SQL Server, or network infrastructure.

BeforeAll {
    $ScriptPath = Join-Path $PSScriptRoot '..\Deploy\Install-ClientHealth.ps1'
    $SourceRoot = Join-Path $PSScriptRoot '..'

    # Parse the script AST for static analysis
    $Tokens = $null
    $Errors = $null
    $AST = [System.Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$Tokens, [ref]$Errors)

    # Dot-source to load functions - the entry point is guarded and won't execute
    . $ScriptPath
}

Describe 'Script Integrity' {
    It 'Parses without errors' {
        $Errors.Count | Should -Be 0
    }

    It 'Has CmdletBinding attribute' {
        $AST.ParamBlock.Attributes | Where-Object { $_.TypeName.Name -eq 'CmdletBinding' } |
            Should -Not -BeNullOrEmpty
    }

    It 'Defines all expected parameters' {
        $paramNames = $AST.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath }
        $expected = @('SiteCode','SiteServer','Domain','ManagementPoints','MPHttps','SqlServer','SqlAccessPrincipal',
                      'ClientSharePath','LogSharePath','TargetCollection','ClientVersion',
                      'InstallWebservice','WebserviceServer','WebservicePort','SourceRoot','OutputPath')
        foreach ($p in $expected) {
            $paramNames | Should -Contain $p -Because "Parameter '$p' should be defined"
        }
    }
}

Describe 'Read-ValidatedHost' {
    It 'Is defined as a function' {
        Get-Command Read-ValidatedHost -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
    }

    It 'Has Prompt, Default, Validate, and ErrorMessage parameters' {
        $cmd = Get-Command Read-ValidatedHost
        $cmd.Parameters.Keys | Should -Contain 'Prompt'
        $cmd.Parameters.Keys | Should -Contain 'Default'
        $cmd.Parameters.Keys | Should -Contain 'Validate'
        $cmd.Parameters.Keys | Should -Contain 'ErrorMessage'
    }
}

Describe 'New-ClientHealthConfig' {
    BeforeAll {
        $tempDir = Join-Path $TestDrive 'config-test'
        New-Item -Path $tempDir -ItemType Directory -Force | Out-Null
        $outFile = Join-Path $tempDir 'config.json'

        New-ClientHealthConfig `
            -SiteCode 'TST' `
            -Domain 'test.contoso.com' `
            -ManagementPoints @('mp01.test.contoso.com','mp02.test.contoso.com') `
            -SqlServer 'sql01.test.contoso.com' `
            -LogSharePath '\\filesvr\ClientHealthLogs$' `
            -ClientVersion '5.00.9128.1007' `
            -OutputFile $outFile

        $config = Get-Content $outFile -Raw | ConvertFrom-Json
    }

    It 'Generates valid JSON' {
        { Get-Content $outFile -Raw | ConvertFrom-Json } | Should -Not -Throw
    }

    It 'Sets the correct site code' {
        $config.Client.SiteCode | Should -BeExactly 'TST'
    }

    It 'Sets the correct domain' {
        $config.Client.Domain | Should -BeExactly 'test.contoso.com'
    }

    It 'Sets the correct client version' {
        $config.Client.Version | Should -BeExactly '5.00.9128.1007'
    }

    It 'Persists Management Points as a typed array under Client.ManagementPoints' {
        $config.Client.ManagementPoints.Count | Should -Be 2
        $config.Client.ManagementPoints | Should -Contain 'mp01.test.contoso.com'
        $config.Client.ManagementPoints | Should -Contain 'mp02.test.contoso.com'
    }

    It 'Requires at least one non-empty Management Point' {
        {
            New-ClientHealthConfig `
                -SiteCode 'TST' `
                -Domain 'test.contoso.com' `
                -ManagementPoints @('   ') `
                -SqlServer 'sql01.test.contoso.com' `
                -LogSharePath '\\filesvr\ClientHealthLogs$' `
                -ClientVersion '5.00.9128.1007' `
                -OutputFile (Join-Path $TestDrive 'empty-mp.json')
        } | Should -Throw '*Management Point is required*'
    }

    It 'Rejects malformed Management Point values' {
        {
            New-ClientHealthConfig `
                -SiteCode 'TST' `
                -Domain 'test.contoso.com' `
                -ManagementPoints @('http://mp01.test.contoso.com') `
                -SqlServer 'sql01.test.contoso.com' `
                -LogSharePath '\\filesvr\ClientHealthLogs$' `
                -ClientVersion '5.00.9128.1007' `
                -OutputFile (Join-Path $TestDrive 'bad-mp.json')
        } | Should -Throw '*Invalid Management Point*'
    }

    It 'Does not bake SMSMP / /mp into ClientInstallProperties (script picks at runtime)' {
        $mpProp = $config.ClientInstallProperties | Where-Object { $_ -match '^SMSMP=' -or $_ -match '^/mp:' }
        $mpProp | Should -BeNullOrEmpty
    }

    It 'Sets MPHttps to false by default' {
        $config.Client.MPHttps | Should -BeFalse
    }

    It 'Does not include /Source in ClientInstallProperties' {
        $sourceProp = $config.ClientInstallProperties | Where-Object { $_ -match '/Source:' }
        $sourceProp | Should -BeNullOrEmpty
    }

    It 'Sets the SQL server in Logging' {
        $config.Logging.SQL.Server | Should -BeExactly 'sql01.test.contoso.com'
    }

    It 'Enables SQL logging' {
        $config.Logging.SQL.Enabled | Should -BeTrue
    }

    It 'Sets the log share path' {
        $config.Logging.Share | Should -BeExactly '\\filesvr\ClientHealthLogs$'
    }

    It 'Sets LocalFiles to ProgramData path' {
        $config.LocalFiles | Should -BeExactly 'C:\ProgramData\ConfigMgrClientHealth'
    }

    It 'Has AutoUpgrade enabled' {
        $config.Client.AutoUpgrade | Should -BeTrue
    }

    It 'Does not write deprecated Client.Share field' {
        $config.Client.PSObject.Properties.Name | Should -Not -Contain 'Share'
    }

    It 'Has 7 services defined' {
        $config.Services.Count | Should -Be 7
    }

    It 'All service names are safe for WMI filters' {
        foreach ($svc in $config.Services) {
            $svc.Name | Should -Match '^[a-zA-Z0-9_\-\.]+$'
        }
    }

    It 'Has ccmexec in services list' {
        $config.Services.Name | Should -Contain 'ccmexec'
    }

    It 'Has all expected top-level keys' {
        $expected = @('LocalFiles','Client','ClientInstallProperties','Logging','Options','Services','Remediation','Sites')
        foreach ($key in $expected) {
            $config.PSObject.Properties.Name | Should -Contain $key
        }
    }

    It 'Has Sites.Default section' {
        $config.Sites.PSObject.Properties.Name | Should -Contain 'Default'
    }

    It 'Has Options.HardwareInventory with Days' {
        $config.Options.HardwareInventory.Days | Should -BeGreaterThan 0
    }

    It 'Has cache size set to 16GB' {
        $config.Client.Cache.Size | Should -Be 16384
    }
}

Describe 'Test-SqlConnection' {
    It 'Is defined as a function' {
        Get-Command Test-SqlConnection -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
    }

    It 'Returns $false for an unreachable server' {
        Test-SqlConnection -Server 'nonexistent.invalid.local' | Should -BeFalse
    }
}

Describe 'Test-PortNumber' {
    It 'Is defined as a function' {
        Get-Command Test-PortNumber -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
    }

    It 'Accepts valid TCP ports' {
        Test-PortNumber -Value '5000' | Should -BeTrue
        Test-PortNumber -Value '65535' | Should -BeTrue
    }

    It 'Rejects invalid TCP ports' {
        Test-PortNumber -Value '0' | Should -BeFalse
        Test-PortNumber -Value '65536' | Should -BeFalse
        Test-PortNumber -Value 'abc' | Should -BeFalse
    }
}

Describe 'New-FileShare' {
    It 'Is defined as a function' {
        Get-Command New-FileShare -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
    }

    It 'Rejects invalid UNC paths' {
        { New-FileShare -UncPath 'C:\NotAShare' } | Should -Throw '*Invalid UNC path*'
    }

    It 'Has UncPath as mandatory parameter' {
        $cmd = Get-Command New-FileShare
        $cmd.Parameters['UncPath'].Attributes |
            Where-Object { $_ -is [System.Management.Automation.ParameterAttribute] -and $_.Mandatory } |
            Should -Not -BeNullOrEmpty
    }

    It 'Can grant change access for writable log shares' {
        $cmd = Get-Command New-FileShare
        $cmd.Parameters.Keys | Should -Contain 'ChangeAccess'
    }

    It 'Wizard creates the log share writable by computer accounts, not Everyone' {
        $scriptContent = Get-Content $ScriptPath -Raw
        $scriptContent | Should -Match 'New-FileShare\s+-UncPath\s+\$LogSharePath.*-ChangeAccess\s+\(Get-DefaultLogWriterPrincipal\)'
        $scriptContent | Should -Not -Match '-ChangeAccess\s+''Everyone'''
    }

    It 'Default log writer is Domain Computers on a domain member' {
        $savedDomain = $env:USERDOMAIN
        try {
            $env:USERDOMAIN = 'CONTOSO'
            Get-DefaultLogWriterPrincipal | Should -Be 'CONTOSO\Domain Computers'
        }
        finally { $env:USERDOMAIN = $savedDomain }
    }
}

Describe 'Get-SqlScriptBatch' {
    It 'Runs every batch after USE ClientHealth in the ClientHealth database' {
        $batches = @(Get-SqlScriptBatch -Path (Join-Path $PSScriptRoot '..\CreateDatabase.sql'))
        $batches[0].Database | Should -Be 'master'
        $batches[0].Query | Should -Match 'CREATE DATABASE ClientHealth'
        $tableBatch = $batches | Where-Object { $_.Query -match 'CREATE TABLE dbo\.Clients' }
        $tableBatch.Database | Should -Be 'ClientHealth'
        $versionBatch = $batches | Where-Object { $_.Query -match 'dbo\.Configuration' -and $_.Query -match 'INSERT' }
        $versionBatch.Database | Should -Be 'ClientHealth'
    }

    It 'Removes USE statements and skips comment-only batches' {
        $sql = Join-Path $TestDrive 'batches.sql'
        Set-Content -Path $sql -Value "-- header`r`nGO`r`nUSE [Foo];`r`n-- only a comment`r`nGO`r`nSELECT 1`r`nGO"
        $batches = @(Get-SqlScriptBatch -Path $sql)
        $batches.Count | Should -Be 1
        $batches[0].Database | Should -Be 'Foo'
        $batches[0].Query | Should -Not -Match 'USE'
    }
}

Describe 'Test-IsLocalComputer' {
    It 'Treats the computer name, its FQDN, and localhost as local' {
        Test-IsLocalComputer -Name $env:COMPUTERNAME | Should -BeTrue
        Test-IsLocalComputer -Name 'localhost' | Should -BeTrue
        Test-IsLocalComputer -Name ([System.Net.Dns]::GetHostEntry($env:COMPUTERNAME).HostName) | Should -BeTrue
    }

    It 'Treats another host as remote' {
        Test-IsLocalComputer -Name 'not-this-host.contoso.com' | Should -BeFalse
    }
}

Describe 'Copy-SourceFiles' {
    BeforeAll {
        $tempSource = Join-Path $TestDrive 'source'
        $tempTarget = Join-Path $TestDrive 'target'
        $tempDeploy = Join-Path $tempSource 'Deploy'
        New-Item -Path $tempSource -ItemType Directory -Force | Out-Null
        New-Item -Path $tempDeploy -ItemType Directory -Force | Out-Null

        # Create minimal source files
        Set-Content (Join-Path $tempSource 'ConfigMgrClientHealth.ps1') -Value '# main script'
        Set-Content (Join-Path $tempDeploy 'Deploy-ClientHealthPackage.ps1') -Value '# deploy'
        $configFile = Join-Path $TestDrive 'config.json'
        Set-Content $configFile -Value '{"test": true}'
    }

    It 'Copies all required files to the target directory' {
        Copy-SourceFiles -SourceRoot $tempSource -TargetPath $tempTarget -ConfigFile $configFile

        Test-Path (Join-Path $tempTarget 'ConfigMgrClientHealth.ps1') | Should -BeTrue
        Test-Path (Join-Path $tempTarget 'config.json') | Should -BeTrue
        Test-Path (Join-Path $tempTarget 'Deploy-ClientHealthPackage.ps1') | Should -BeTrue
    }

    It 'Creates the target directory if it does not exist' {
        $newTarget = Join-Path $TestDrive 'newtarget'
        Copy-SourceFiles -SourceRoot $tempSource -TargetPath $newTarget -ConfigFile $configFile
        Test-Path $newTarget | Should -BeTrue
    }

    It 'Throws when main script is missing' {
        $emptySource = Join-Path $TestDrive 'emptysource'
        New-Item -Path $emptySource -ItemType Directory -Force | Out-Null
        { Copy-SourceFiles -SourceRoot $emptySource -TargetPath $tempTarget -ConfigFile $configFile } |
            Should -Throw '*not found*'
    }
}

Describe 'New-MECMObjects' {
    It 'Is defined as a function' {
        Get-Command New-MECMObjects -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
    }

    It 'Has all required parameters' {
        $cmd = Get-Command New-MECMObjects
        $required = @('SiteCode','SiteServer','SourcePath','TargetCollection','DetectionScript','RemediationScript')
        foreach ($p in $required) {
            $cmd.Parameters[$p].Attributes |
                Where-Object { $_ -is [System.Management.Automation.ParameterAttribute] -and $_.Mandatory } |
                Should -Not -BeNullOrEmpty -Because "Parameter '$p' should be mandatory"
        }
    }

    Context 'Rerun against existing objects' {
        BeforeAll {
            foreach ($name in 'Get-CMPackage', 'New-CMPackage', 'Update-CMDistributionPoint', 'Get-CMProgram', 'New-CMProgram',
                              'Get-CMDistributionPointGroup', 'Start-CMContentDistribution', 'Get-CMConfigurationItem',
                              'New-CMConfigurationItem', 'Add-CMComplianceSettingScript', 'Remove-CMConfigurationItem',
                              'Get-CMBaseline', 'New-CMBaseline', 'Set-CMBaseline', 'New-CMBaselineDeployment',
                              'New-CMSchedule', 'Get-CMPackageDeployment', 'New-CMPackageDeployment') {
                Set-Item -Path "function:global:$name" -Value { }
            }
            # Parameter filters need declared parameters on the stub.
            function global:Get-CMBaselineDeployment { [CmdletBinding()] param($Name, $CollectionName, [switch]$Fast) }
            function global:Set-CMPackageDeployment { [CmdletBinding()] param($PackageId, $StandardProgramName, $CollectionName, $RerunBehavior, $SoftwareInstallation) }
            function global:Set-CMComplianceSettingScript { [CmdletBinding()] param($InputObject, $SettingName, $DiscoveryScriptLanguage, $DiscoveryScriptText, $RemediationScriptLanguage, $RemediationScriptText, $Is64Bit) }
            function global:Get-CMSite { [CmdletBinding()] param($SiteCode) $SiteCode }
            function global:Invoke-CMWmiQuery {
                [CmdletBinding(SupportsShouldProcess)] param($Query)
                if ($PSCmdlet.ShouldProcess($Query)) { [pscustomobject]@{ ThisSiteCode = 'TST' } }
            }
            $script:SavedAdminUiPath = $env:SMS_ADMIN_UI_PATH
            $env:SMS_ADMIN_UI_PATH = Join-Path $TestDrive 'AdminConsole\bin\i386'
        }

        AfterAll {
            $env:SMS_ADMIN_UI_PATH = $script:SavedAdminUiPath
            foreach ($item in @(Get-ChildItem function:global:*-CM*)) { Remove-Item -Path "function:global:$($item.Name)" -ErrorAction SilentlyContinue }
        }

        BeforeEach {
            Mock Test-Path { $true }
            Mock Import-Module { }
            Mock Get-PSDrive { [pscustomobject]@{ Name = 'TST'; Root = 'cm.contoso.com' } }
            Mock Set-Location { }
            Mock Get-CMPackage { [pscustomobject]@{ PackageID = 'TST00001' } }
            Mock Get-CMProgram { [pscustomobject]@{ ProgramName = 'Deploy' } }
            Mock Get-CMDistributionPointGroup { @() }
            Mock Get-CMConfigurationItem { [pscustomobject]@{ CI_ID = 1 } }
            Mock Get-CMBaseline { [pscustomobject]@{ CI_ID = 2 } }
            # The real SMS_BaselineAssignment object has TargetCollectionID and no CollectionName.
            Mock Get-CMBaselineDeployment { [pscustomobject]@{ AssignmentID = 3; TargetCollectionID = 'TST00010' } }
            Mock New-CMBaselineDeployment { }
            Mock Get-CMPackageDeployment { [pscustomobject]@{ AdvertisementID = 'TST20000' } }
            Mock Set-CMPackageDeployment { }
            Mock New-CMPackageDeployment { }
            Mock Set-CMComplianceSettingScript { }
        }

        It 'Updates the scripts in an existing configuration item' {
            New-MECMObjects -SiteCode 'TST' -SiteServer 'cm.contoso.com' -SourcePath '\\cm\share' `
                -TargetCollection 'Lab Collection' -DetectionScript 'd' -RemediationScript 'r'

            Should -Invoke Set-CMComplianceSettingScript -Times 1 -ParameterFilter {
                $SettingName -eq 'ClientHealth LastRun Check' -and $DiscoveryScriptText -eq 'd' -and $RemediationScriptText -eq 'r'
            }
        }

        It 'Lets the existing staging deployment run outside maintenance windows' {
            New-MECMObjects -SiteCode 'TST' -SiteServer 'cm.contoso.com' -SourcePath '\\cm\share' `
                -TargetCollection 'Lab Collection' -DetectionScript 'd' -RemediationScript 'r'

            Should -Invoke Set-CMPackageDeployment -Times 1 -ParameterFilter { $SoftwareInstallation -eq $true }
        }

        It 'Does not create a second baseline deployment for the same collection' {
            New-MECMObjects -SiteCode 'TST' -SiteServer 'cm.contoso.com' -SourcePath '\\cm\share' `
                -TargetCollection 'Lab Collection' -DetectionScript 'd' -RemediationScript 'r'

            Should -Invoke Get-CMBaselineDeployment -Times 1 -ParameterFilter { $CollectionName -eq 'Lab Collection' }
            Should -Invoke New-CMBaselineDeployment -Times 0
        }

        It 'Updates the existing package deployment instead of creating one' {
            New-MECMObjects -SiteCode 'TST' -SiteServer 'cm.contoso.com' -SourcePath '\\cm\share' `
                -TargetCollection 'Lab Collection' -DetectionScript 'd' -RemediationScript 'r'

            Should -Invoke Set-CMPackageDeployment -Times 1 -ParameterFilter { $RerunBehavior -eq 'AlwaysRerunProgram' }
            Should -Invoke New-CMPackageDeployment -Times 0
        }
    }
}

Describe 'Install-ClientHealthWebservice' {
    It 'Is defined as a function' {
        Get-Command Install-ClientHealthWebservice -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
    }

    It 'Has SourceRoot, TargetServer, SqlServer, and Port parameters' {
        $cmd = Get-Command Install-ClientHealthWebservice
        $cmd.Parameters.Keys | Should -Contain 'SourceRoot'
        $cmd.Parameters.Keys | Should -Contain 'TargetServer'
        $cmd.Parameters.Keys | Should -Contain 'SqlServer'
        $cmd.Parameters.Keys | Should -Contain 'Port'
    }
}

Describe 'New-ClientHealthDatabase' {
    It 'Is defined as a function' {
        Get-Command New-ClientHealthDatabase -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
    }

    It 'Has SqlServer and SqlScriptPath as mandatory parameters' {
        $cmd = Get-Command New-ClientHealthDatabase
        foreach ($p in @('SqlServer','SqlScriptPath')) {
            $cmd.Parameters[$p].Attributes |
                Where-Object { $_ -is [System.Management.Automation.ParameterAttribute] -and $_.Mandatory } |
                Should -Not -BeNullOrEmpty -Because "Parameter '$p' should be mandatory"
        }
    }

    It 'Does not grant database access to BUILTIN Users' {
        $scriptContent = Get-Content $ScriptPath -Raw
        $scriptContent | Should -Not -Match 'BUILTIN\\Users'
        $scriptContent | Should -Match 'AccessPrincipal'
        $scriptContent | Should -Match 'IS_ROLEMEMBER'
    }
}

Describe 'Security' {
    BeforeAll {
        $scriptContent = Get-Content $ScriptPath -Raw
    }

    It 'Does not use Invoke-Expression' {
        $iexCalls = $AST.FindAll({
            $args[0] -is [System.Management.Automation.Language.CommandAst] -and
            $args[0].GetCommandName() -eq 'Invoke-Expression'
        }, $true)
        $iexCalls.Count | Should -Be 0
    }

    It 'Does not contain hardcoded passwords' {
        $scriptContent | Should -Not -Match 'password\s*=\s*[''"][^''"]+[''"]'
    }

    It 'SQL connection uses Trusted_Connection (no embedded credentials)' {
        $scriptContent | Should -Match 'Trusted_Connection=True'
        $scriptContent | Should -Not -Match 'Password=[^;]+;'
    }

    It 'Does not use ConvertTo-SecureString with plaintext' {
        $scriptContent | Should -Not -Match 'ConvertTo-SecureString\s+[''"][^''"]+[''"]'
    }
}

Describe 'Static Analysis: No em-dashes in executable code' {
    BeforeAll {
        $scriptContent = Get-Content $ScriptPath -Raw
        # Remove comment lines for this check
        $codeOnly = ($scriptContent -split "`n" | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
    }

    It 'Contains no em-dash characters in executable code' {
        # U+2014 em-dash breaks PowerShell 5.1 string expressions
        $codeOnly | Should -Not -Match ([char]0x2014)
    }
}

Describe 'Generated config compatibility with main script' {
    BeforeAll {
        $tempDir = Join-Path $TestDrive 'compat-test'
        New-Item -Path $tempDir -ItemType Directory -Force | Out-Null
        $outFile = Join-Path $tempDir 'config.json'

        New-ClientHealthConfig `
            -SiteCode 'TST' `
            -Domain 'test.contoso.com' `
            -ManagementPoints @('mp01.test.contoso.com') `
            -SqlServer 'sql01.test.contoso.com' `
            -LogSharePath '\\filesvr\Logs$' `
            -ClientVersion '5.00.9128.1007' `
            -OutputFile $outFile

        $config = Get-Content $outFile -Raw | ConvertFrom-Json
    }

    It 'SiteCode matches 3-character pattern expected by main script' {
        $config.Client.SiteCode | Should -Match '^[A-Za-z0-9]{3}$'
    }

    It 'ClientInstallProperties is an array' {
        @($config.ClientInstallProperties).Count | Should -BeGreaterThan 0
    }

    It 'Has SMSSITECODE in ClientInstallProperties' {
        $config.ClientInstallProperties | Where-Object { $_ -match '^SMSSITECODE=' } |
            Should -Not -BeNullOrEmpty
    }

    It 'Has DNSSUFFIX in ClientInstallProperties' {
        $config.ClientInstallProperties | Where-Object { $_ -match '^DNSSUFFIX=' } |
            Should -Not -BeNullOrEmpty
    }

    It 'Logging.TimeFormat is a valid value' {
        $config.Logging.TimeFormat | Should -BeIn @('ClientLocal', 'UTC')
    }

    It 'All service states are valid' {
        foreach ($svc in $config.Services) {
            $svc.State | Should -BeIn @('Running', 'Stopped', '')
        }
    }

    It 'Has Options.RefreshComplianceState with Days' {
        $config.Options.RefreshComplianceState.Days | Should -BeGreaterThan 0
    }

    It 'Has Remediation.ClientWUAHandler with Days' {
        $config.Remediation.ClientWUAHandler.Days | Should -BeGreaterThan 0
    }
}
