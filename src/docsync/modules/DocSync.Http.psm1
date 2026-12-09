Set-StrictMode -Version 2.0

function ConvertTo-DocSyncResponseText {
    <#
      Windows PowerShell 5.1 decodes text responses without a charset as ISO-8859-1,
      corrupting UTF-8 content. The API responses are UTF-8, so decode the raw body bytes.
    #>
    param([Parameter(Mandatory = $true)]$Response)

    if ($Response.RawContentStream -is [System.IO.MemoryStream]) {
        $text = (New-Object System.Text.UTF8Encoding($false)).GetString($Response.RawContentStream.ToArray())
        return $text.TrimStart([char]0xFEFF)
    }
    return [string]$Response.Content
}

function Invoke-DocSyncTransport {
    <#
      Performs one HTTPS GET. Returns a [pscustomobject] with StatusCode,
      Content and TransportCategory. Raw exception messages are never returned.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Uri,
        [hashtable]$Headers = @{},
        [int]$TimeoutSeconds = 30
    )

    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    }
    catch { }

    try {
        $response = Invoke-WebRequest -Uri $Uri -Headers $Headers -Method Get -UseBasicParsing `
            -MaximumRedirection 0 -TimeoutSec $TimeoutSeconds -ErrorAction Stop
        return [pscustomobject]@{
            StatusCode        = [int]$response.StatusCode
            Content           = ConvertTo-DocSyncResponseText -Response $response
            TransportCategory = $null
        }
    }
    catch [System.Net.WebException] {
        $webEx = $_.Exception
        if ($webEx.Status -eq [System.Net.WebExceptionStatus]::Timeout) {
            return [pscustomobject]@{ StatusCode = 0; Content = $null; TransportCategory = 'TIMEOUT' }
        }
        $resp = $webEx.Response
        if ($null -ne $resp) {
            $code = [int]$resp.StatusCode
            $body = $null
            try {
                $reader = New-Object System.IO.StreamReader($resp.GetResponseStream())
                $body = $reader.ReadToEnd()
                $reader.Close()
            }
            catch { $body = $null }
            return [pscustomobject]@{ StatusCode = $code; Content = $body; TransportCategory = $null }
        }
        return [pscustomobject]@{ StatusCode = 0; Content = $null; TransportCategory = 'NETWORK_ERROR' }
    }
    catch {
        return [pscustomobject]@{ StatusCode = 0; Content = $null; TransportCategory = 'NETWORK_ERROR' }
    }
}

function Invoke-DocSyncRequest {
    <#
      Calls the injected transport and maps the outcome to a sanitized result.
      Result: [pscustomobject]{ Ok, Category, StatusCode, Json }.
      Json is set only for a 200 response that parses as a JSON object or array.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Uri,
        [hashtable]$Headers = @{},
        [int]$TimeoutSeconds = 30,
        [Parameter(Mandatory = $true)][scriptblock]$Transport
    )

    $raw = & $Transport $Uri $Headers $TimeoutSeconds
    if ($null -ne $raw.TransportCategory) {
        return New-DocSyncResult -Ok $false -Category $raw.TransportCategory -StatusCode 0
    }

    $code = [int]$raw.StatusCode
    if ($code -eq 401 -or $code -eq 403) { return New-DocSyncResult -Ok $false -Category 'AUTH_FAILED' -StatusCode $code }
    if ($code -eq 404) { return New-DocSyncResult -Ok $false -Category 'NOT_FOUND' -StatusCode $code }
    if ($code -ge 300 -and $code -lt 400) { return New-DocSyncResult -Ok $false -Category 'UNUSABLE_RESPONSE' -StatusCode $code }
    if ($code -ge 400) { return New-DocSyncResult -Ok $false -Category 'API_ERROR' -StatusCode $code }
    if ($code -ne 200) { return New-DocSyncResult -Ok $false -Category 'UNUSABLE_RESPONSE' -StatusCode $code }

    try {
        $json = ConvertFrom-Json -InputObject ([string]$raw.Content) -ErrorAction Stop
    }
    catch {
        return New-DocSyncResult -Ok $false -Category 'UNUSABLE_RESPONSE' -StatusCode $code
    }
    return New-DocSyncResult -Ok $true -Category $null -StatusCode $code -Json $json
}

function New-DocSyncResult {
    param(
        [bool]$Ok,
        [AllowNull()][string]$Category,
        [int]$StatusCode,
        $Json = $null
    )
    return [pscustomobject]@{ Ok = $Ok; Category = $Category; StatusCode = $StatusCode; Json = $Json }
}
