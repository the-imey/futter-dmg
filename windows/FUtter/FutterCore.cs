using System.Runtime.InteropServices;

namespace FUtter;

internal static class FutterCore
{
    private const string Dll = "futter_core";

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate void EventCallback(IntPtr user, IntPtr eventJson);

    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern IntPtr futter_catalog_json();

    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern IntPtr futter_last_error();

    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern int futter_prepare_asset(
        [MarshalAs(UnmanagedType.LPUTF8Str)] string archivePath,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string outputPath,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string expectedSha256);

    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern IntPtr futter_asr_create(
        [MarshalAs(UnmanagedType.LPUTF8Str)] string modelPath,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string vadPath,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string? paraPath,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string language,
        uint threads,
        IntPtr errorBuffer,
        UIntPtr errorLength);

    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern int futter_asr_start(IntPtr engine);

    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern int futter_asr_push(
        IntPtr engine,
        float[] samples,
        UIntPtr sampleCount,
        EventCallback callback,
        IntPtr user);

    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern int futter_asr_finish(IntPtr engine, EventCallback callback, IntPtr user);

    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern void futter_asr_destroy(IntPtr engine);

    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern uint futter_core_abi_version();

    internal static uint AbiVersion => futter_core_abi_version();

    internal static string CatalogJson()
    {
        var ptr = futter_catalog_json();
        return ptr == IntPtr.Zero ? "{}" : Marshal.PtrToStringUTF8(ptr) ?? "{}";
    }

    internal static string LastError()
    {
        var ptr = futter_last_error();
        return ptr == IntPtr.Zero ? "" : Marshal.PtrToStringUTF8(ptr) ?? "";
    }

    internal static IntPtr Create(
        string modelPath,
        string vadPath,
        string? paraPath,
        string language,
        out string error)
    {
        const int capacity = 2048;
        var buffer = Marshal.AllocHGlobal(capacity);
        try
        {
            Marshal.WriteByte(buffer, 0);
            var handle = futter_asr_create(modelPath, vadPath, paraPath, language, 4, buffer, (UIntPtr)capacity);
            if (handle == IntPtr.Zero)
            {
                error = Marshal.PtrToStringUTF8(buffer) ?? LastError();
                if (string.IsNullOrWhiteSpace(error)) error = "Could not load the speech model.";
            }
            else
            {
                error = "";
            }
            return handle;
        }
        finally
        {
            Marshal.FreeHGlobal(buffer);
        }
    }

    internal static int Start(IntPtr handle) => futter_asr_start(handle);

    internal static int Push(IntPtr handle, float[] samples, EventCallback callback, IntPtr user) =>
        futter_asr_push(handle, samples, (UIntPtr)samples.Length, callback, user);

    internal static int Finish(IntPtr handle, EventCallback callback, IntPtr user) =>
        futter_asr_finish(handle, callback, user);

    internal static void Destroy(IntPtr handle) => futter_asr_destroy(handle);

    internal static (bool Ok, string Error) PrepareAsset(string archive, string output, string sha256)
    {
        var result = futter_prepare_asset(archive, output, sha256);
        return result == 0 ? (true, "") : (false, string.IsNullOrWhiteSpace(LastError()) ? "The downloaded model could not be verified." : LastError());
    }
}
