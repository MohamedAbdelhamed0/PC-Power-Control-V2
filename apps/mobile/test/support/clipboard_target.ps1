param([switch]$CheckEmpty, [switch]$VerifyAndClear)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
if ($CheckEmpty) {
    $clipboard = [Windows.Forms.Clipboard]::GetDataObject()
    if ($null -ne $clipboard -and @($clipboard.GetFormats($false)).Count -ne 0) {
        throw 'The clipboard already has content. The live clipboard test requires an empty clipboard.'
    }
    return
}
if ($VerifyAndClear) {
    $expected = ('https://example.test/' + [char]0xe9 + ' ' + [char]::ConvertFromUtf32(0x1f408) +
        "`n  " + ('"' * 12000) + "`t")
    $copied = [Windows.Forms.Clipboard]::GetText([Windows.Forms.TextDataFormat]::UnicodeText)
    if ($copied -cne $expected) { throw 'Windows clipboard text did not match the test payload.' }
    [Windows.Forms.Clipboard]::Clear()
    'Windows clipboard preserved the link, Unicode, quotes, newline, and tab.'
}
