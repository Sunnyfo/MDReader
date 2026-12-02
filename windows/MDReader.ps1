# MDReader 本地服务（Windows）—— 支持多个文件并排打开
# 架构：常驻单例服务 + 文件注册表(token -> 路径)，每个文件一个独立 URL，
#       双击新 .md 时向服务注册并让浏览器新开一个标签，互不影响。
param(
    [string]$ArgFile = "",
    [switch]$Associate = $false
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$root = Split-Path -Parent $MyInvocation.MyCommand.Definition
$htmlPath = Join-Path $root 'reader.html'

# 端口：固定端口，便于一次性注册 URL 权限（见 install.bat）
$Port = 18999
$Base = "http://127.0.0.1:$Port"

# ---------- 仅做文件关联（无需管理员，写入 HKCU） ----------
if ($Associate) {
    $bat = Join-Path $root 'MDReader.bat'
    $progId = 'MDReader.mdfile'
    $cmd = '\"' + $bat + '\" \"%1\"'
    $exts = @('.md', '.markdown', '.mdown', '.mkd')
    foreach ($ext in $exts) {
        & reg add "HKCU\Software\Classes\$ext" /ve /t REG_SZ /d $progId /f | Out-Null
    }
    & reg add "HKCU\Software\Classes\$progId" /ve /t REG_SZ /d "Markdown Document" /f | Out-Null
    & reg add "HKCU\Software\Classes\$progId\DefaultIcon" /ve /t REG_SZ /d ("`"" + $bat + "`",0") /f | Out-Null
    & reg add "HKCU\Software\Classes\$progId\shell\open\command" /ve /t REG_SZ /d $cmd /f | Out-Null
    [System.Windows.Forms.MessageBox]::Show(
        "已关联 .md / .markdown / .mdown / .mkd 到 MD Reader。`n之后双击 Markdown 文件即可用 MD Reader 打开。",
        "MD Reader") | Out-Null
    exit 0
}

# ---------- 文本读取：自动识别 UTF-8 / GBK(系统默认) ----------
function Get-FileText([string]$p) {
    $bytes = [System.IO.File]::ReadAllBytes($p)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        return [System.Text.Encoding]::UTF8.GetString($bytes, 3, $bytes.Length - 3)
    }
    try {
        $s = [System.Text.Encoding]::UTF8.GetString($bytes)
        if ($s.IndexOf([char]0xFFFD) -lt 0) { return $s }
    } catch { }
    return [System.Text.Encoding]::Default.GetString($bytes)
}

# ---------- 探测本地服务是否已在运行 ----------
function Test-ServiceRunning {
    $client = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $iar = $client.BeginConnect('127.0.0.1', $Port, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne(400)) { return $false }
        $client.EndConnect($iar)
        return $true
    } catch {
        return $false
    } finally {
        if ($client) { try { $client.Close() } catch { } }
    }
}

# ---------- 客户端模式：服务已在跑，注册新文件并让浏览器开新标签 ----------
if (Test-ServiceRunning) {
    if ($ArgFile -and (Test-Path $ArgFile)) {
        try {
            $payload = @{ path = $ArgFile } | ConvertTo-Json -Compress
            $req = [System.Net.HttpWebRequest]::Create("$Base/api/open")
            $req.Method = 'POST'
            $req.ContentType = 'application/json; charset=utf-8'
            $data = [System.Text.Encoding]::UTF8.GetBytes($payload)
            $req.ContentLength = $data.Length
            $st = $req.GetRequestStream()
            $st.Write($data, 0, $data.Length)
            $st.Close()
            $res = $req.GetResponse()
            $rd = New-Object System.IO.StreamReader($res.GetResponseStream(), [System.Text.Encoding]::UTF8)
            $respJson = $rd.ReadToEnd()
            $rd.Close(); $res.Close()
            $token = ($respJson | ConvertFrom-Json).token
            # 不同 token = 不同 URL = 浏览器新开一个标签
            Start-Process "$Base/doc/$token"
        } catch {
            [System.Windows.Forms.MessageBox]::Show("打开文件失败：`n$($_.Exception.Message)", "MD Reader") | Out-Null
        }
    } else {
        Start-Process "$Base/"
    }
    exit 0
}

# ---------- 服务端模式：首次启动，常驻监听 ----------
if (-not (Test-Path $htmlPath)) {
    [System.Windows.Forms.MessageBox]::Show("找不到 reader.html，请确认程序文件完整。", "MD Reader") | Out-Null
    exit 1
}

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("$Base/")
try {
    $listener.Start()
}
catch {
    # 尝试自动注册 URL 权限（需管理员）
    try {
        Start-Process powershell -Verb RunAs -ArgumentList "-NoProfile -Command `"netsh http add urlacl url=$Base/ user=Everyone`"" -Wait
        $listener.Start()
    }
    catch {
        [System.Windows.Forms.MessageBox]::Show(
            "无法在端口 $Port 启动本地服务。请右键 install.bat → 以管理员身份运行一次，或手动执行：`n netsh http add urlacl url=$Base/ user=Everyone`n`n$($_.Exception.Message)",
            "MD Reader") | Out-Null
        exit 1
    }
}

# 文件注册表：token -> 路径。GetContext() 串行处理，字典访问无并发问题。
$docs = @{}
function New-Token { [guid]::NewGuid().ToString('N').Substring(0, 8) }

$startUrl = "$Base/"
if ($ArgFile -and (Test-Path $ArgFile)) {
    $t = New-Token
    $docs[$t] = $ArgFile
    $startUrl = "$Base/doc/$t"
}
Start-Process $startUrl

$running = $true
while ($listener.IsListening) {
    try { $ctx = $listener.GetContext() }
    catch { break }
    $req = $ctx.Request
    $resp = $ctx.Response
    $local = $req.Url.LocalPath

    try {
        if ($local -eq '/' -or $local -eq '/index.html' -or $local -like '/doc/*') {
            # 阅读器页面（每个文件独占一个 /doc/<token> 路径）
            $buf = [System.Text.Encoding]::UTF8.GetBytes([System.IO.File]::ReadAllText($htmlPath, [System.Text.Encoding]::UTF8))
            $resp.ContentType = 'text/html; charset=utf-8'
            $resp.OutputStream.Write($buf, 0, $buf.Length)
        }
        elseif ($local -eq '/api/content') {
            $token = $req.QueryString['id']
            if ($token -and $docs.ContainsKey($token) -and (Test-Path $docs[$token])) {
                $path = $docs[$token]
                $text = Get-FileText $path
                $name = Split-Path $path -Leaf
                $obj = @{ text = $text; path = $path; name = $name } | ConvertTo-Json -Compress
                $buf = [System.Text.Encoding]::UTF8.GetBytes($obj)
                $resp.ContentType = 'application/json; charset=utf-8'
                $resp.OutputStream.Write($buf, 0, $buf.Length)
            }
            else { $resp.StatusCode = 204 }
        }
        elseif ($local -eq '/api/open' -and $req.HttpMethod -eq 'POST') {
            # 注册一个新文件，返回它的 token
            $rd = New-Object System.IO.StreamReader($req.InputStream, [System.Text.Encoding]::UTF8)
            $body = $rd.ReadToEnd()
            $p = ($body | ConvertFrom-Json).path
            $token = New-Token
            if ($p -and (Test-Path $p)) { $docs[$token] = $p }
            else { $docs[$token] = '' }
            $obj = @{ token = $token } | ConvertTo-Json -Compress
            $buf = [System.Text.Encoding]::UTF8.GetBytes($obj)
            $resp.ContentType = 'application/json; charset=utf-8'
            $resp.OutputStream.Write($buf, 0, $buf.Length)
        }
        elseif ($local -eq '/api/reveal' -and $req.HttpMethod -eq 'POST') {
            $rd = New-Object System.IO.StreamReader($req.InputStream)
            $body = $rd.ReadToEnd()
            $p = ($body | ConvertFrom-Json).path
            if ($p) {
                $arg = '/select,"' + $p + '"'
                Start-Process explorer -ArgumentList $arg
            }
            $resp.StatusCode = 200
        }
        elseif ($local -eq '/api/exit') {
            # 彻底关闭常驻服务
            $running = $false
            $resp.StatusCode = 200
        }
        else {
            $resp.StatusCode = 404
        }
    }
    catch {
        try { $resp.StatusCode = 500 } catch { }
    }
    finally {
        try { $resp.OutputStream.Close() } catch { }
    }
    if (-not $running) { break }
}
$listener.Stop()
$listener.Close()
exit 0
