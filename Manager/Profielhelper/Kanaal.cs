using System;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using System.Threading;
using Microsoft.Win32.SafeHandles;

public static class PcomProfileChannel
{
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetNamedPipeServerProcessId(SafePipeHandle pipe, out int processId);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetNamedPipeClientProcessId(SafePipeHandle pipe, out int processId);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool OpenProcessToken(IntPtr process, uint access, out SafeFileHandle token);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool GetTokenInformation(SafeFileHandle token, int informationClass, out int value, int size, out int returned);

    public static void CheckServer(SafePipeHandle pipe, int expectedPid, string sid, int session)
    {
        int actualPid;
        if (!GetNamedPipeServerProcessId(pipe, out actualPid) || actualPid != expectedPid || session == 0)
            throw new UnauthorizedAccessException("Onverwachte server van het profielkanaal.");
        using (var peer = Process.GetProcessById(actualPid))
        {
            if (peer.SessionId != session) throw new UnauthorizedAccessException("Profielkanaal komt uit een andere sessie.");
            SafeFileHandle token;
            if (!OpenProcessToken(peer.Handle, 8, out token)) throw new UnauthorizedAccessException("Onleesbaar Windows-token.");
            using (token)
            using (var identity = new WindowsIdentity(token.DangerousGetHandle()))
            {
                int elevated, returned;
                if (identity.User.Value != sid || !GetTokenInformation(token, 20, out elevated, sizeof(int), out returned) || elevated != 0)
                    throw new UnauthorizedAccessException("Profielkanaal vereist de gewone sessie van dezelfde gebruiker.");
            }
        }
    }

    public static void CheckClient(SafePipeHandle pipe, Process expected)
    {
        int actualPid;
        if (expected.HasExited || !GetNamedPipeClientProcessId(pipe, out actualPid) || actualPid != expected.Id)
            throw new UnauthorizedAccessException("Onverwachte client van het profielkanaal.");
    }

    public static string Receive(PipeStream pipe, int limit, int milliseconds)
    {
        using (var timeout = new CancellationTokenSource(milliseconds))
        using (timeout.Token.Register(() => pipe.Dispose()))
        using (var content = new MemoryStream())
        {
            byte[] buffer = new byte[1];
            while (content.Length <= limit)
            {
                int count = pipe.ReadAsync(buffer, 0, 1, timeout.Token).GetAwaiter().GetResult();
                if (count == 0) throw new IOException("Profielkanaal onderbroken.");
                if (buffer[0] == 10)
                    return new UTF8Encoding(false, true).GetString(content.ToArray());
                if (buffer[0] < 32) throw new IOException("Ongeldig controleteken in profielkanaal.");
                content.WriteByte(buffer[0]);
            }
            throw new IOException("Profielbericht overschrijdt de limiet.");
        }
    }

    public static void Send(PipeStream pipe, string message, int milliseconds)
    {
        if (message.Length > 8192 || message.IndexOfAny(new[] { '\r', '\n' }) >= 0)
            throw new IOException("Ongeldig profielbericht.");
        byte[] bytes = new UTF8Encoding(false, true).GetBytes(message + "\n");
        using (var timeout = new CancellationTokenSource(milliseconds))
        using (timeout.Token.Register(() => pipe.Dispose()))
        {
            pipe.WriteAsync(bytes, 0, bytes.Length, timeout.Token).GetAwaiter().GetResult();
        }
    }
}
