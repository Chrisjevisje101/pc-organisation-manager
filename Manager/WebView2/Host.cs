using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using System.Security.Principal;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

[assembly: TargetFramework(".NETFramework,Version=v4.8.1")]

internal static class Program
{
    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool GetTokenInformation(IntPtr token, int informationClass, out int value, int size, out int returned);

    [STAThread]
    private static void Main()
    {
#if NATIVE_CHECKS
        NativeChecks.Log("Start");
#endif
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        using (var identity = WindowsIdentity.GetCurrent())
        {
            int elevated, returned;
            if (!GetTokenInformation(identity.Token, 20, out elevated, sizeof(int), out returned) || elevated != 0)
            {
                MessageBox.Show("Start deze app met gewone gebruikersrechten.", "PC Organisation Manager");
                return;
            }
            bool created;
            string instanceName = @"Local\PCOrganisationManager.WebView2." + identity.User.Value;
#if NATIVE_CHECKS
            instanceName += ".NativeChecks";
#endif
            using (var instance = new Mutex(true, instanceName, out created))
            {
                if (!created)
                {
                    MessageBox.Show("De nieuwe Manager staat al open.", "PC Organisation Manager");
                    return;
                }
                try { Application.Run(new ManagerWindow()); }
                catch (Exception)
                {
                    ManagerWindow.OfferFallback("De native toepassing kon niet starten. Controleer het buildpakket en .NET Framework 4.8.1.");
                }
                finally { instance.ReleaseMutex(); }
            }
        }
    }
}

internal sealed class ManagerWindow : Form
{
    private const string Origin = "https://pc-manager.invalid/";
    private const string Document = Origin + "index.html";
    private const string Policy = "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";
    private static readonly HashSet<string> Routes = new HashSet<string>(StringComparer.Ordinal)
    { "overzicht", "automatisering", "bestanden", "duplicaten", "onedrive", "backup", "rapporten", "diagnostiek", "instellingen", "content" };
    private static readonly Dictionary<string, string> Assets = new Dictionary<string, string>(StringComparer.Ordinal)
    {
        { "index.html", "text/html; charset=utf-8" },
        { "style.css", "text/css; charset=utf-8" },
        { "icons.js", "text/javascript; charset=utf-8" },
        { "live.js", "text/javascript; charset=utf-8" }
    };

    private readonly WebView2 web = new WebView2 { Dock = DockStyle.Fill, Visible = false };
    private readonly Label status = new Label { Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleCenter, Text = "PC Organisation Manager wordt geladen…" };
    private readonly CancellationTokenSource lifetime = new CancellationTokenSource();
    private readonly ReadBridge bridge = new ReadBridge();
    private readonly System.Windows.Forms.Timer startup = new System.Windows.Forms.Timer { Interval = 20000 };
    private CoreWebView2 core;
    private ulong navigation;
    private int generation;
    private bool ready;
    private bool failed;
    private bool writing;

    internal ManagerWindow()
    {
        Text = "PC Organisation Manager";
        AutoScaleMode = AutoScaleMode.Dpi;
        StartPosition = FormStartPosition.CenterScreen;
        ClientSize = new Size(1210, 780);
        MinimumSize = new Size(390, 350);
        Controls.Add(web);
        Controls.Add(status);
        startup.Tick += (s, e) => Failure("De gebundelde interface reageert niet. Open desgewenst WinForms.");
        Shown += async (s, e) => await Initialize();
        FormClosed += (s, e) => { startup.Dispose(); lifetime.Cancel(); };
    }

    private async Task Initialize()
    {
        startup.Start();
        try
        {
            CoreWebView2Environment.GetAvailableBrowserVersionString();
            string profile = "Profiel-v1";
#if NATIVE_CHECKS
            profile = NativeChecks.IsActionFixture ? "NativeChecks-" + new DirectoryInfo(AppDomain.CurrentDomain.BaseDirectory).Parent.Parent.Parent.Name : "NativeChecks-v1";
#endif
            string data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PCOrganisationManager.WebView2", profile);
            ReadBridge.CheckPlainPath(data);
            var environment = await CoreWebView2Environment.CreateAsync(null, data);
            if (IsDisposed || failed) return;
            await web.EnsureCoreWebView2Async(environment);
            if (IsDisposed || failed) return;
            core = web.CoreWebView2;
            core.Settings.AreHostObjectsAllowed = false;
            core.Settings.AreDefaultScriptDialogsEnabled = false;
            core.Settings.AreDevToolsEnabled = false;
            core.Settings.AreDefaultContextMenusEnabled = false;
            core.Settings.AreBrowserAcceleratorKeysEnabled = false;
            core.Settings.IsWebMessageEnabled = true;
            core.Settings.IsPasswordAutosaveEnabled = false;
            core.Settings.IsGeneralAutofillEnabled = false;
            core.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All, CoreWebView2WebResourceRequestSourceKinds.All);
            core.WebResourceRequested += OnResource;
            core.NavigationStarting += OnNavigationStarting;
            core.NavigationCompleted += OnNavigationCompleted;
            core.FrameNavigationStarting += (s, e) => e.Cancel = true;
            core.NewWindowRequested += (s, e) => e.Handled = true;
            core.DownloadStarting += (s, e) => { e.Cancel = true; e.Handled = true; };
            core.PermissionRequested += (s, e) => { e.State = CoreWebView2PermissionState.Deny; e.SavesInProfile = false; };
            core.LaunchingExternalUriScheme += (s, e) => e.Cancel = true;
            core.ProcessFailed += (s, e) => BeginInvoke(new Action(() => Failure("Een WebView2-proces is uitgevallen. Open desgewenst WinForms.")));
            core.WebMessageReceived += OnMessage;
            core.Navigate(Document);
        }
        catch (Exception ex)
        {
#if NATIVE_CHECKS
            NativeChecks.Log("Initialisatie " + ex.GetType().Name + " " + ex.HResult);
#else
            GC.KeepAlive(ex);
#endif
            Failure("WebView2 kon niet initialiseren. Controleer de aanwezige Evergreen Runtime en open desgewenst WinForms.");
        }
    }

    internal static bool IsDocument(string uri)
    {
        if (uri == Document || uri == Document + "#") return true;
        return uri != null && uri.StartsWith(Document + "#", StringComparison.Ordinal) && Routes.Contains(uri.Substring(Document.Length + 1));
    }

    private void OnNavigationStarting(object sender, CoreWebView2NavigationStartingEventArgs e)
    {
        if (!IsDocument(e.Uri))
        {
            e.Cancel = true;
            return;
        }
        ready = false;
        navigation = e.NavigationId;
        generation++;
    }

    private void OnNavigationCompleted(object sender, CoreWebView2NavigationCompletedEventArgs e)
    {
        if (failed || e.NavigationId != navigation) return;
        if (!e.IsSuccess || !IsDocument(core.Source))
        {
            Failure("Het gebundelde scherm kon niet worden geladen.");
            return;
        }
        ready = true;
        status.Visible = false;
        web.Visible = true;
#if NATIVE_CHECKS
        NativeChecks.Log("Navigatie gereed " + core.Source);
#endif
        core.PostWebMessageAsJson("{\"v\":1,\"ready\":true}");
    }

    private void OnResource(object sender, CoreWebView2WebResourceRequestedEventArgs e)
    {
        string uri = e.Request.Uri;
        string name = uri.StartsWith(Origin, StringComparison.Ordinal) ? uri.Substring(Origin.Length) : "";
        string type;
        bool document = e.ResourceContext == CoreWebView2WebResourceContext.Document;
        if (e.Request.Method != "GET" || e.RequestedSourceKind != CoreWebView2WebResourceRequestSourceKinds.Document ||
            !Assets.TryGetValue(name, out type) || document != (name == "index.html"))
        {
            e.Response = core.Environment.CreateWebResourceResponse(null, 403, "Forbidden", "Cache-Control: no-store");
            return;
        }
        var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(name);
        e.Response = core.Environment.CreateWebResourceResponse(stream, 200, "OK",
            "Content-Type: " + type + "\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nContent-Security-Policy: " + Policy);
    }

    private async void OnMessage(object sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        if (!ready || failed || !IsDocument(core.Source) || !IsDocument(e.Source)) return;
        int documentGeneration = generation;
        string json = e.WebMessageAsJson;
        var request = ReadBridge.Parse(json);
        if (request == null)
        {
            core.PostWebMessageAsJson(ReadBridge.Error(ReadBridge.Correlate(json), "invalid_request", "Ongeldig verzoek."));
            return;
        }
        if (request.Version != 1)
        {
            BeginInvoke(new Action(() => Failure("De interface gebruikt een andere versie van het bridgeprotocol.")));
            return;
        }
        startup.Stop();
        if (request.Action == "bridge.ready")
        {
#if NATIVE_CHECKS
            BeginInvoke(new Action(async () => await NativeChecks.Run(this, web, core)));
#endif
            return;
        }
        var response = request.WriteArgs == null
            ? await bridge.ReadAsync(request, lifetime.Token)
            : await ConfirmAndWrite(request, documentGeneration);
        if (IsDisposed || !ready || failed || documentGeneration != generation || !IsDocument(core.Source)) return;
        try { core.PostWebMessageAsJson(response); }
        catch (Exception) { Failure("De verbinding met de interface is onderbroken."); }
    }

    private async Task<string> ConfirmAndWrite(ReadRequest request, int documentGeneration)
    {
        if (writing) return ReadBridge.Error(request.Id, "busy", "Een andere aanvraag wordt verwerkt.");
        writing = true;
        try
        {
            if (ReadBridge.IsProfileAction(request.Action))
                return await bridge.WriteProfileAsync(request);
            string message = ReadBridge.Confirmations[request.Action];
            var args = request.WriteArgs;
            if (request.Action == "settings.save")
                message += "\r\n\r\n" + args["key"] + " · " + args["before"] + " → " + args["value"];
            if (request.Action == "rule.draft")
                message += "\r\n\r\n" + args["title"] + "\r\n" +
                    ((int)args["source"] == 0 ? "Downloads" : "Inbox") + " → " + args["target"] +
                    "\r\nPatroon: " + args["pattern"] + "\r\nPrioriteit: " + args["priority"];
            if (request.Action == "rule.toggle")
                message = ((bool)args["enabled"] ? "Deze regel goedkeuren en automatisch laten uitvoeren?" : "Deze regel uitschakelen?") +
                    "\r\n\r\n" + args["summary"];
            if (request.Action == "batch.restore")
                message += "\r\n\r\nBatch " + args["batchid"];
            if (request.Action == "file.move")
                message += "\r\n\r\n" + ((int)args["source"] == 0 ? "Downloads" : "Inbox") + " · " +
                    args["name"] + "\r\nDoelmap: " + args["target"];
            if (request.Action == "media.organize")
                message += "\r\n\r\n" + args["count"] + " bestanden naar Inbox\\Downloads\\Media.";
            if (request.Action == "cloud.backup")
                message += "\r\n\r\nBevestigde vrije ruimte: " + args["free"] + " MiB. Geldigheid: 30 minuten.";
            if (request.Action == "version.restore")
                message += "\r\n\r\nVersie " + ((string)args["reference"]).Substring(65,12) + "\r\nNieuw bestand: " + args["target"];
            DialogResult decision;
#if NATIVE_CHECKS
            decision = NativeChecks.Confirm(this, message);
#else
            decision = MessageBox.Show(this, message, "PC Organisation Manager", MessageBoxButtons.YesNo,
                MessageBoxIcon.Question, MessageBoxDefaultButton.Button2);
#endif
            if (decision != DialogResult.Yes)
                return ReadBridge.Error(request.Id, "cancelled", "Aanvraag geannuleerd.");
            if (IsDisposed || !ready || failed || documentGeneration != generation || !IsDocument(core.Source))
                return ReadBridge.Error(request.Id, "interrupted", "Het scherm is gewijzigd. Aanvraag geannuleerd.");
            return await bridge.WriteAsync(request, lifetime.Token);
        }
        finally { writing = false; }
    }

    private void Failure(string message)
    {
        if (failed || IsDisposed) return;
        failed = true;
        ready = false;
        startup.Stop();
        lifetime.Cancel();
        web.Visible = false;
        status.Text = message;
        status.Visible = true;
#if NATIVE_CHECKS
        NativeChecks.Log("Terugval beschikbaar " + message);
#else
        OfferFallback(message);
#endif
        if (!IsDisposed) Close();
    }

    internal static void OfferFallback(string message)
    {
        if (MessageBox.Show(message + "\r\n\r\nDe bestaande WinForms Manager openen?", "PC Organisation Manager",
            MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2) != DialogResult.Yes) return;
        try
        {
            using (LaunchWinForms()) { }
        }
        catch (Exception) { MessageBox.Show("Open Manager\\Start-Manager.cmd om WinForms te starten.", "PC Organisation Manager"); }
    }

    internal static Process LaunchWinForms()
    {
        string script = Path.GetFullPath(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, @"..\..\Start-Manager.cmd"));
        ReadBridge.CheckPlainPath(script);
        var start = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "cmd.exe"), @"/d /c .\Start-Manager.cmd")
        {
            WorkingDirectory = Path.GetDirectoryName(script), UseShellExecute = false, CreateNoWindow = true
        };
        // The unchanged legacy start script may be launched from a host started by PowerShell 7.
        start.EnvironmentVariables["PSModulePath"] = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\Modules");
        return Process.Start(start);
    }
}
