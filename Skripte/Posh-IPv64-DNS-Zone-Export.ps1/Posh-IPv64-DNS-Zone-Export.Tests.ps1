BeforeAll {
    $script:ExportScript = Join-Path $PSScriptRoot 'Posh-IPv64-DNS-Zone-Export.ps1'
}

Describe 'IPv64 DNS-Zonenexport' {
    BeforeEach {
        Mock Invoke-RestMethod {
            [PSCustomObject]@{
                data = @(
                    [PSCustomObject]@{
                        name = 'example.test'
                        records = @(
                            [PSCustomObject]@{
                                type = 'A'
                                fqdn = 'www.example.test'
                                content = '192.0.2.1'
                                ttl = 300
                            }
                        )
                    }
                )
            }
        }
    }

    It 'exportiert eine Zone ohne echten API-Aufruf' {
        & $script:ExportScript -ApiKey 'test-key' -BackupRoot $TestDrive

        $zoneFiles = @(Get-ChildItem -Path $TestDrive -Filter 'example.test.zone' -Recurse -File)
        $zoneFiles.Count | Should -Be 1
        Get-Content -Path $zoneFiles[0].FullName -Raw |
            Should -Match 'www\.example\.test\. 300 IN A 192\.0\.2\.1'
        Should -Invoke Invoke-RestMethod -Times 1 -Exactly
    }

    It 'weist einen API-Key aus Leerzeichen vor dem API-Aufruf ab' {
        { & $script:ExportScript -ApiKey '   ' -BackupRoot $TestDrive } | Should -Throw
        Should -Invoke Invoke-RestMethod -Times 0 -Exactly
    }

    It 'liest den API-Key aus der angegebenen Datei' {
        $keyFile = Join-Path $TestDrive 'api-key.txt'
        Set-Content -Path $keyFile -Value 'file-key' -NoNewline

        & $script:ExportScript -ApiKeyFile $keyFile -BackupRoot $TestDrive

        Should -Invoke Invoke-RestMethod -Times 1 -Exactly
    }

    It 'bricht bei fehlender API-Key-Datei vor dem API-Aufruf ab' {
        $keyFile = Join-Path $TestDrive 'missing-api-key.txt'

        { & $script:ExportScript -ApiKeyFile $keyFile -BackupRoot $TestDrive } | Should -Throw
        Should -Invoke Invoke-RestMethod -Times 0 -Exactly
    }
}
