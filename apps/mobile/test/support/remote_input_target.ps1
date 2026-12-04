param([switch]$PresentationKeys, [switch]$GamepadKeys, [switch]$TrackpadInput)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

function Send-Event($message) {
    [Console]::WriteLine(($message | ConvertTo-Json -Compress -Depth 4))
}

function Get-RemotePoint($control, $x, $y) {
    $point = $control.PointToScreen([Drawing.Point]::new($x, $y))
    $bounds = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    @{
        x = ($point.X - $bounds.Left) / ($bounds.Width - 1)
        y = ($point.Y - $bounds.Top) / ($bounds.Height - 1)
    }
}

$form = [Windows.Forms.Form]::new()
$form.Text = 'PC Power Control input test'
$form.StartPosition = 'CenterScreen'
$form.ClientSize = [Drawing.Size]::new(460, 245)
$form.TopMost = $true
$edit = [Windows.Forms.TextBox]::new()
$edit.SetBounds(20, 18, 420, 38)
$panel = [Windows.Forms.Panel]::new()
$panel.SetBounds(20, 72, 420, 120)
$panel.BackColor = [Drawing.Color]::LightGray
$next = [Windows.Forms.TextBox]::new()
$next.SetBounds(20, 194, 420, 32)
$edit.TabIndex = 0
$next.TabIndex = 1
$form.Controls.AddRange([Windows.Forms.Control[]]@($edit, $panel, $next))
$next.add_GotFocus({ Send-Event @{ type = 'next_focus' } })
$next.add_KeyDown({
    if ($_.KeyCode -eq [Windows.Forms.Keys]::Enter) {
        Send-Event @{ type = 'next_enter'; value = $next.Text }
        $_.SuppressKeyPress = $true
    }
})

if ($PresentationKeys) {
    $edit.add_PreviewKeyDown({
        if ([string]$_.KeyCode -in @('Left', 'Right')) { $_.IsInputKey = $true }
    })
    $edit.add_KeyDown({
        if ([string]$_.KeyCode -in @('Left', 'Right', 'B')) {
            Send-Event @{ type = 'presentation_key'; key = [string]$_.KeyCode }
            $_.SuppressKeyPress = $true
        }
    })
}
if ($GamepadKeys) {
    Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class GamepadWindow { [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow(); }'
    $edit.add_KeyDown({ Send-Event @{ type = 'gamepad_down'; key = [string]$_.KeyCode } })
    $edit.add_KeyUp({ Send-Event @{ type = 'gamepad_up'; key = [string]$_.KeyCode } })
}
if ($TrackpadInput) {
    $edit.add_MouseDown({ Send-Event @{ type = 'edit_click'; x = $_.X } })
}
$edit.add_TextChanged({ Send-Event @{ type = 'text'; value = $edit.Text } })
$panel.add_MouseMove({ Send-Event @{ type = 'move'; x = $_.X; y = $_.Y } })
$panel.add_MouseDown({ Send-Event @{ type = 'down'; button = [string]$_.Button } })
$panel.add_MouseUp({ Send-Event @{ type = 'up'; button = [string]$_.Button } })
$form.add_Shown({
    $form.Activate()
    $null = $edit.Focus()
    if ($TrackpadInput) {
        [Windows.Forms.Cursor]::Position = $edit.PointToScreen([Drawing.Point]::new(100, 10))
    }
    Send-Event @{
        type = 'ready'
        foreground = (!$GamepadKeys -or [GamepadWindow]::GetForegroundWindow() -eq $form.Handle)
        panel = Get-RemotePoint $panel 130 60
        edit = Get-RemotePoint $edit 300 9
    }
})
try { [Windows.Forms.Application]::Run($form) } finally { $form.Dispose() }
