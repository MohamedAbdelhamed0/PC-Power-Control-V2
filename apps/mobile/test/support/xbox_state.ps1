$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition '
using System;
using System.Runtime.InteropServices;
public static class XboxState {
    [StructLayout(LayoutKind.Sequential)]
    public struct Gamepad {
        public ushort Buttons;
        public byte LeftTrigger;
        public byte RightTrigger;
        public short LeftX, LeftY, RightX, RightY;
    }
    [StructLayout(LayoutKind.Sequential)]
    public struct State { public uint Packet; public Gamepad Pad; }
    [DllImport("xinput1_4.dll")]
    public static extern uint XInputGetState(uint index, out State state);
}'
$states = @(foreach ($slot in 0..3) {
    $state = [XboxState+State]::new()
    if ([XboxState]::XInputGetState($slot, [ref]$state) -eq 0) {
        @{ index = $slot; buttons = $state.Pad.Buttons; lx = $state.Pad.LeftX; rt = $state.Pad.RightTrigger }
    }
})
ConvertTo-Json -Compress -InputObject $states
