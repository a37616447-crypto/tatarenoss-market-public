param([int]$Port = 8080)

$root = (Resolve-Path (Join-Path $PSScriptRoot 'webapp')).Path
$mime = @{
    '.html' = 'text/html; charset=utf-8'
    '.css'  = 'text/css; charset=utf-8'
    '.js'   = 'application/javascript; charset=utf-8'
    '.json' = 'application/json; charset=utf-8'
    '.svg'  = 'image/svg+xml'
    '.png'  = 'image/png'
    '.jpg'  = 'image/jpeg'
    '.webp' = 'image/webp'
    '.ico'  = 'image/x-icon'
}

# TcpListener, а не HttpListener: последний привязан к конкретному хосту
# и отдаёт 400 на запросы из туннеля, где Host — внешний домен.
$listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Any, $Port)
$listener.Start()
Write-Host "serving $root on http://localhost:$Port/"

function Send-Response {
    param($Stream, [int]$Code, [string]$Status, [byte[]]$Body, [string]$Type)

    $head = "HTTP/1.1 $Code $Status`r`n" +
            "Content-Type: $Type`r`n" +
            "Content-Length: $($Body.Length)`r`n" +
            "Cache-Control: no-store`r`n" +
            "Connection: close`r`n`r`n"

    $bytes = [System.Text.Encoding]::ASCII.GetBytes($head)
    $Stream.Write($bytes, 0, $bytes.Length)
    if ($Body.Length) { $Stream.Write($Body, 0, $Body.Length) }
    $Stream.Flush()
}

try {
    while ($true) {
        $client = $listener.AcceptTcpClient()
        try {
            $client.ReceiveTimeout = 5000
            $client.SendTimeout = 15000
            $stream = $client.GetStream()

            $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::ASCII, $false, 1024, $true)
            $request = $reader.ReadLine()
            if (-not $request) { continue }

            # дочитываем заголовки, иначе клиент ждёт
            while ($true) {
                $line = $reader.ReadLine()
                if ($null -eq $line -or $line -eq '') { break }
            }

            $target = ($request -split ' ')[1]
            if (-not $target) { $target = '/' }
            $rel = [Uri]::UnescapeDataString(($target -split '\?')[0]).TrimStart('/')
            if ([string]::IsNullOrWhiteSpace($rel)) { $rel = 'index.html' }

            $full = $null
            try { $full = (Resolve-Path -LiteralPath (Join-Path $root $rel) -ErrorAction Stop).Path } catch {}

            if ($full -and $full.StartsWith($root, [StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $full -PathType Leaf)) {
                $body = [System.IO.File]::ReadAllBytes($full)
                $ext = [System.IO.Path]::GetExtension($full).ToLower()
                $type = if ($mime.ContainsKey($ext)) { $mime[$ext] } else { 'application/octet-stream' }
                Send-Response $stream 200 'OK' $body $type
                Write-Host "200 $rel"
            }
            else {
                $body = [System.Text.Encoding]::UTF8.GetBytes('not found')
                Send-Response $stream 404 'Not Found' $body 'text/plain; charset=utf-8'
                Write-Host "404 $rel"
            }
        }
        catch {
            Write-Host "err: $($_.Exception.Message)"
        }
        finally {
            $client.Close()
        }
    }
}
finally {
    $listener.Stop()
}
