using System;
using System.Runtime.InteropServices;

namespace DiroManaged;

/// <summary>
/// Functions exported to native code with C names. Their C declarations are in
/// Diro/CSharp/DiroManaged.h, which Swift imports via the bridging header.
/// </summary>
public static class Exports
{
    [UnmanagedCallersOnly(EntryPoint = "diro_cs_add")]
    public static int Add(int a, int b) => Calculator.Add(a, b);

    [UnmanagedCallersOnly(EntryPoint = "diro_cs_greeting")]
    public static IntPtr Greeting(IntPtr name)
    {
        string who = Marshal.PtrToStringUTF8(name) ?? "world";
        return Marshal.StringToCoTaskMemUTF8(Greeter.Greet(who));
    }

    [UnmanagedCallersOnly(EntryPoint = "diro_cs_runtime")]
    public static IntPtr Runtime() =>
        Marshal.StringToCoTaskMemUTF8(
            $"{RuntimeInformation.FrameworkDescription} on {RuntimeInformation.RuntimeIdentifier}");

    [UnmanagedCallersOnly(EntryPoint = "diro_cs_free")]
    public static void Free(IntPtr ptr) => Marshal.FreeCoTaskMem(ptr);
}
