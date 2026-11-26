' ============================================================
'  Antigravity Proxy Launcher  (open-source, generic edition)
'
'  WHAT IT DOES
'  Launches Antigravity with proxy environment variables so that
'  its Go backend (resources\bin\language_server.exe) can reach
'  the network through a local proxy.
'
'  WHY THIS IS NEEDED
'  Antigravity = Electron shell + Go backend. The AI/model traffic
'  is issued by language_server.exe, a Go binary that resolves
'  proxies via net/http.ProxyFromEnvironment. Go does NOT read the
'  Windows system proxy registry key, so enabling "system proxy"
'  in Clash only covers the Electron half. Environment variables
'  are the only channel that reaches the Go half.
'
'  DESIGN PRINCIPLES
'  - Does NOT modify, replace, or create any shortcuts.
'  - Does NOT write the registry or any global environment variable.
'  - Everything is process-local and disappears on exit.
'  - No hardcoded usernames, drive letters, or absolute user paths.
'
'  ENCODING NOTE
'  Pure ASCII on purpose: cscript.exe on Chinese Windows parses
'  .vbs as ANSI/GBK; UTF-8 Chinese comments would break parsing.
' ============================================================

Option Explicit

Dim WSH, FSO
Dim proxyPort, proxyUrl, appPath, proxyHost

Set WSH = CreateObject("WScript.Shell")
Set FSO = CreateObject("Scripting.FileSystemObject")

' ---------- 1. locate Antigravity.exe ----------
appPath = FindApp()
If appPath = "" Then
    MsgBox "Antigravity.exe not found." & vbCrLf & vbCrLf & _
           "Tried: %LOCALAPPDATA%\Programs\antigravity, PATH," & vbCrLf & _
           "registry App Paths, and common install folders." & vbCrLf & vbCrLf & _
           "Set ANTIGRAVITY_PATH to the full path of Antigravity.exe" & _
           " and run this script again.", _
           vbExclamation, "Antigravity Proxy Launcher"
    WScript.Quit 1
End If

' ---------- 2. resolve local proxy address ----------
proxyHost = "127.0.0.1"
proxyPort = FindProxyPort()
If proxyPort = "" Then proxyPort = "7897"
proxyUrl = "http://" & proxyHost & ":" & proxyPort

' ---------- 3. inject proxy env into this process ----------
Dim env
Set env = WSH.Environment("PROCESS")
env("HTTP_PROXY")  = proxyUrl
env("HTTPS_PROXY") = proxyUrl
env("ALL_PROXY")   = proxyUrl

' Loopback must be excluded. The Go backend talks to its own local
' sidecar services on 127.0.0.1 (host bridge, swarm gateway).
' NOTE: Go has a built-in loopback bypass, but keeping NO_PROXY
' explicit also covers Node/other components and documents intent.
env("NO_PROXY")    = "localhost,127.0.0.1,::1,0.0.0.0,*.local"

' ---------- 4. launch ----------
WSH.Run """" & appPath & """", 1, False

' ============================================================
'  Locate Antigravity.exe. Priority:
'    1. ANTIGRAVITY_PATH environment variable (explicit override)
'    2. %LOCALAPPDATA%\Programs\antigravity\Antigravity.exe
'    3. %ProgramFiles%\Antigravity\Antigravity.exe  (and x86)
'    4. PATH lookup
'    5. Registry App Paths
' ============================================================
Function FindApp()
    Dim override, c(6), n, i, p, found

    ' 1. explicit override
    override = WSH.ExpandEnvironmentStrings("%ANTIGRAVITY_PATH%")
    If override <> "" And override <> "%ANTIGRAVITY_PATH%" Then
        override = Replace(override, """", "")
        If FSO.FileExists(override) Then
            FindApp = override
            Exit Function
        End If
    End If

    ' 2-3. candidate folders (all from environment variables)
    n = 0
    c(n) = WSH.ExpandEnvironmentStrings("%LOCALAPPDATA%") & "\Programs\antigravity\Antigravity.exe": n = n + 1
    c(n) = WSH.ExpandEnvironmentStrings("%ProgramFiles%") & "\Antigravity\Antigravity.exe": n = n + 1
    c(n) = WSH.ExpandEnvironmentStrings("%ProgramFiles(x86)%") & "\Antigravity\Antigravity.exe": n = n + 1
    c(n) = WSH.ExpandEnvironmentStrings("%ProgramFiles%") & "\Antigravity IDE\Antigravity IDE.exe": n = n + 1
    c(n) = WSH.ExpandEnvironmentStrings("%LOCALAPPDATA%") & "\Programs\Antigravity IDE\Antigravity IDE.exe": n = n + 1

    For i = 0 To n - 1
        If FSO.FileExists(c(i)) Then
            FindApp = c(i)
            Exit Function
        End If
    Next

    ' 4. PATH lookup
    found = SearchPath("Antigravity.exe")
    If found <> "" Then
        FindApp = found
        Exit Function
    End If

    ' 5. registry App Paths
    found = RegAppPath()
    If found <> "" Then FindApp = found
End Function

' ============================================================
'  Search a file via the PATH environment variable.
' ============================================================
Function SearchPath(fileName)
    Dim dirs, arr, i, p
    SearchPath = ""
    dirs = WSH.ExpandEnvironmentStrings("%PATH%")
    arr = Split(dirs, ";")
    For i = 0 To UBound(arr)
        If Trim(arr(i)) <> "" Then
            p = Trim(arr(i))
            If Right(p, 1) = "\" Then p = Left(p, Len(p) - 1)
            If FSO.FileExists(p & "\" & fileName) Then
                SearchPath = p & "\" & fileName
                Exit Function
            End If
        End If
    Next
End Function

' ============================================================
'  Read App Paths registry entry:
'  HKLM\Software\Microsoft\Windows\CurrentVersion\App Paths\Antigravity.exe
' ============================================================
Function RegAppPath()
    Dim key, v
    RegAppPath = ""
    On Error Resume Next
    key = "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\Antigravity.exe\(Default)"
    v = WSH.RegRead(key)
    If Err.Number = 0 And v <> "" Then
        v = Replace(v, """", "")
        If FSO.FileExists(v) Then RegAppPath = v
    End If
    Err.Clear
    On Error GoTo 0
End Function

' ============================================================
'  Resolve the local proxy port. Priority:
'    1. ANTIGRAVITY_PROXY env var (full URL, e.g. http://127.0.0.1:7897)
'    2. Clash Verge Rev config: verge_mixed_port in verge.yaml
'    3. Clash Verge Rev runtime: mixed-port in config.yaml
'    4. Windows system proxy (HKCU Internet Settings\ProxyServer)
'    5. fallback 7897
'
'  Returns only the port number, or "" if nothing found.
' ============================================================
Function FindProxyPort()
    Dim u, cfgDir, p

    ' 1. explicit override: ANTIGRAVITY_PROXY=http://host:port
    u = WSH.ExpandEnvironmentStrings("%ANTIGRAVITY_PROXY%")
    If u <> "" And u <> "%ANTIGRAVITY_PROXY%" Then
        p = ParsePort(u)
        If p <> "" Then
            FindProxyPort = p
            Exit Function
        End If
    End If

    ' 2-3. Clash Verge Rev configs
    cfgDir = WSH.ExpandEnvironmentStrings("%APPDATA%") & _
             "\io.github.clash-verge-rev.clash-verge-rev"
    p = ReadPortFrom(cfgDir & "\verge.yaml", "verge_mixed_port")
    If p <> "" Then
        FindProxyPort = p
        Exit Function
    End If
    p = ReadPortFrom(cfgDir & "\config.yaml", "mixed-port")
    If p <> "" Then
        FindProxyPort = p
        Exit Function
    End If

    ' 4. Windows system proxy registry
    p = SystemProxyPort()
    If p <> "" Then
        FindProxyPort = p
        Exit Function
    End If

    ' 5. nothing found
    FindProxyPort = ""
End Function

' ============================================================
'  Extract port from a URL like http://127.0.0.1:7897
' ============================================================
Function ParsePort(url)
    Dim s, i, v
    ParsePort = ""
    s = Replace(url, "http://", "")
    s = Replace(s, "https://", "")
    s = Replace(s, "socks5://", "")
    i = InStrRev(s, ":")
    If i > 0 Then
        v = Mid(s, i + 1)
        If IsNumeric(v) Then
            If CInt(v) > 0 And CInt(v) < 65536 Then ParsePort = CStr(CInt(v))
        End If
    End If
End Function

' ============================================================
'  Read Windows system proxy port from HKCU Internet Settings.
'  Result format: 127.0.0.1:7897
' ============================================================
Function SystemProxyPort()
    Dim v, s, i
    SystemProxyPort = ""
    On Error Resume Next
    v = WSH.RegRead("HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings\ProxyServer")
    If Err.Number = 0 And v <> "" Then
        i = InStrRev(v, ":")
        If i > 0 Then
            s = Mid(v, i + 1)
            If IsNumeric(s) Then
                If CInt(s) > 0 And CInt(s) < 65536 Then SystemProxyPort = CStr(CInt(s))
            End If
        End If
    End If
    Err.Clear
    On Error GoTo 0
End Function

' ============================================================
'  Read first matching integer from a simple YAML file.
'  Example lines:
'      verge_mixed_port: 7897
'      mixed-port: 7897
' ============================================================
Function ReadPortFrom(path, key)
    Dim ts, line, val, idx
    ReadPortFrom = ""
    If Not FSO.FileExists(path) Then Exit Function

    On Error Resume Next
    Set ts = FSO.OpenTextFile(path, 1)
    If Err.Number <> 0 Then
        Err.Clear
        On Error GoTo 0
        Exit Function
    End If
    On Error GoTo 0

    Do While Not ts.AtEndOfStream
        line = Trim(ts.ReadLine)
        If Left(line, Len(key) + 1) = key & ":" Then
            val = Trim(Mid(line, Len(key) + 2))
            val = Replace(val, """", "")
            idx = InStr(val, " ")
            If idx > 0 Then val = Left(val, idx - 1)
            If IsNumeric(val) And CInt(val) > 0 Then
                ts.Close
                ReadPortFrom = CStr(CInt(val))
                Exit Function
            End If
        End If
    Loop
    ts.Close
End Function
