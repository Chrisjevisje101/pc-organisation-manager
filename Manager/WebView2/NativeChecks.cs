// Compiled only by Build.ps1 -Test. The production executable contains no script driver.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Newtonsoft.Json;

internal static class NativeChecks
{
    private static readonly Stopwatch Watch = Stopwatch.StartNew();
    private static bool started;
    private static readonly string FixtureTargetFile = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "bediening-fixture.txt");
    internal static bool IsActionFixture { get { return File.Exists(FixtureTargetFile); } }
    internal static int NextConfirmation;

    private delegate bool WindowVisitor(IntPtr window, IntPtr parameter);
    [DllImport("kernel32.dll")]
    private static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")]
    private static extern bool EnumThreadWindows(uint thread, WindowVisitor visitor, IntPtr parameter);
    [DllImport("user32.dll")]
    private static extern IntPtr GetDlgItem(IntPtr window, int id);
    [DllImport("user32.dll")]
    private static extern bool PostMessage(IntPtr window, uint message, IntPtr value, IntPtr parameter);

    internal static DialogResult Confirm(Form owner, string message)
    {
        int answer = NextConfirmation;
        using (var timer = new Timer { Interval = 100 })
        {
            if (IsActionFixture && answer != 0)
            {
                timer.Tick += (s, e) => EnumThreadWindows(GetCurrentThreadId(), (window, parameter) =>
                {
                    if (GetDlgItem(window, 6) == IntPtr.Zero || GetDlgItem(window, 7) == IntPtr.Zero) return true;
                    timer.Stop();
                    PostMessage(window, 0x0111, new IntPtr(answer), GetDlgItem(window, answer));
                    return false;
                }, IntPtr.Zero);
                timer.Start();
            }
            return MessageBox.Show(owner, message, "PC Organisation Manager", MessageBoxButtons.YesNo,
                MessageBoxIcon.Question, MessageBoxDefaultButton.Button2);
        }
    }

    internal static void Log(string message)
    {
        File.AppendAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "NativeChecks.log"),
            Watch.ElapsedMilliseconds.ToString(CultureInfo.InvariantCulture) + " ms | " + message + Environment.NewLine);
    }

    private static async Task<T> Read<T>(CoreWebView2 core, string script)
    {
        return JsonConvert.DeserializeObject<T>(await core.ExecuteScriptAsync(script));
    }

    private static async Task Wait(CoreWebView2 core, string condition)
    {
        var timeout = Stopwatch.StartNew();
        while (timeout.Elapsed < TimeSpan.FromSeconds(20))
        {
            if (await Read<bool>(core, condition)) return;
            await Task.Delay(150);
        }
        string outcome = await Read<string>(core, "JSON.stringify({error:pageData()?.error, reading, pending:Boolean(state.pending), page:state.page[0]})");
        throw new TimeoutException(condition + " " + outcome);
    }

    internal static async Task Run(Form window, WebView2 web, CoreWebView2 core)
    {
        if (started) return;
        started = true;
        try
        {
            Log("Handshake; DPI " + window.DeviceDpi + "; runtime " + core.Environment.BrowserVersionString);
            Log("Visibility " + await Read<string>(core, "document.visibilityState"));
            // A locked test desktop can hide the renderer. Exercise explicit reads in that test session.
            await core.ExecuteScriptAsync("Object.defineProperty(document,'hidden',{value:false}); schedule(0)");
            await Wait(core, "Boolean(cache.get('overview.read')?.sections.length)");
            if (IsActionFixture)
            {
                await CheckActions(window, core);
                return;
            }
            Log("Overzicht: eerste gegevens; " + await Read<string>(core, "JSON.stringify(cache.get('overview.read').sections.map(x=>[x.status,x.rows.length]))"));
            CheckProtocol();
            int first = await Read<int>(core, "samples.length");
            await core.ExecuteScriptAsync("schedule(0)");
            await Wait(core, "samples.length > " + first);
            Log("Overzicht: tweede meetpunt");

            var pages = new[] { "overzicht", "automatisering", "bestanden", "duplicaten", "onedrive", "backup", "rapporten", "diagnostiek", "instellingen" };
            foreach (string page in pages)
            {
                await core.ExecuteScriptAsync("location.hash='" + page + "'");
                await Wait(core, "state.page[0]==='" + page + "' && Boolean(pageData()?.sections.length) && !reading");
                if (!await Read<bool>(core, "pageData().sections.every(x=>x.status!=='error')"))
                    throw new InvalidOperationException("Onleesbare productiebron " + page);
                Log(page + " " + await Read<string>(core, "JSON.stringify(pageData().sections.map(x=>[x.status,x.rows.length]))"));
                foreach (string theme in new[] { "light", "dark" })
                {
                    await core.ExecuteScriptAsync("setTheme('" + theme + "')");
                    if (!await Read<bool>(core, "document.documentElement.dataset.theme==='" + theme + "' && !!document.querySelector('main h1')"))
                        throw new InvalidOperationException("Thema " + page);
                    if (page == "overzicht") await Capture(core, "overzicht-" + theme);
                }
                Log(page + " beide thema's");
            }

            await core.ExecuteScriptAsync("location.hash='bestanden'");
            await Wait(core, "state.page[0]==='bestanden' && !reading");
            await core.ExecuteScriptAsync("Array.from(document.querySelectorAll('[data-selection]')).find(el=>el.dataset.selection.endsWith('-voorstellen')).click()");
            await Wait(core, "Boolean(cache.get('files.candidates.move')?.sections.length) && !reading");
            if (!await Read<bool>(core, "cache.get('files.candidates.move').sections[0].status!=='error'"))
                throw new InvalidOperationException("Bestandsvoorstellen onleesbaar.");
            Log("Bestandsvoorstellen " + await Read<string>(core, "cache.get('files.candidates.move').sections[0].status"));

            await core.ExecuteScriptAsync("window.testPrior=cache.get('duplicates.read');location.hash='duplicaten'");
            await Wait(core, "state.page[0]==='duplicaten' && Boolean(pageData()?.sections.length) && pageData()!==window.testPrior && !reading");
            await core.ExecuteScriptAsync("var q=document.querySelector('#groups input');q.value='controle';q.dispatchEvent(new Event('input'));q.focus();document.querySelector('#groups th button').click();");
            if (await Read<bool>(core, "Boolean(pageData().cursor)"))
            {
                await core.ExecuteScriptAsync("refresh(true)");
                await Wait(core, "!reading && pageData().pages > 1");
                Log("Vervolgpaginering " + await Read<int>(core, "pageData().sections[1].rows.length") + " rijen");
            }
            await core.ExecuteScriptAsync("refresh(false)");
            await Wait(core, "!reading");
            if (!await Read<bool>(core, "document.querySelector('#groups input').value==='controle' && document.querySelector('#groups th').getAttribute('aria-sort')==='ascending'"))
                throw new InvalidOperationException("Zoek- of sorteerstatus verloren.");
            Log("Gegevensverversing behoudt zoekterm en sortering");

            foreach (double zoom in new[] { 1.0, 1.25, 1.5, 2.0 })
            {
                web.ZoomFactor = zoom;
                await Task.Delay(300);
                if (!await Read<bool>(core, "document.querySelector('h1').getBoundingClientRect().width > 0 && document.documentElement.scrollWidth <= innerWidth+1"))
                    throw new InvalidOperationException("Viewport " + zoom);
                Log("WebView-zoom " + zoom + " CSS-breedte " + await Read<int>(core, "innerWidth"));
            }
            web.ZoomFactor = 1.0;
            string original = core.Source;
            core.Navigate("https://example.invalid/");
            await Task.Delay(250);
            if (core.Source != original) throw new InvalidOperationException("Externe navigatie");
            core.Navigate("file:///C:/Windows/notepad.exe");
            await Task.Delay(250);
            if (core.Source != original) throw new InvalidOperationException("Lokale navigatie");
            Log("Externe en file:-navigatie geweigerd");
            await CheckResources(core);
            if (!await Read<bool>(core, "Array.from(document.querySelectorAll('main button')).some(el=>el.textContent==='Scan aanvragen' && !el.disabled) && !Array.from(document.scripts).some(el=>el.src.endsWith('/data.js'))"))
                throw new InvalidOperationException("Productiemodus");
            Log("Productiemodus en lokale scanbediening");
            if (!await Read<bool>(core,
                @"(()=>{const probe=table('probe','Test',[['<em>Voorbeeld</em>']],[['Tekst']]);return !probe.querySelector('em') && probe.querySelector('td').textContent==='<em>Voorbeeld</em>'})()"))
                throw new InvalidOperationException("Dynamische tekst onjuist gerenderd.");
            Log("HTML-achtige bronwaarde verschijnt uitsluitend als tekst");
            await CheckAccessibility(core);
            await Measure(core);
            await CheckRendererFailure(window, core);
        }
        catch (Exception ex) { Log("MISLUKT " + ex.GetType().Name + " " + ex.Message); }
        finally { if (!window.IsDisposed) window.Close(); }
    }

    private static async Task SendAction(CoreWebView2 core, string action, string args, string expected, int answer = 6)
    {
        NextConfirmation = answer;
        string id = Guid.NewGuid().ToString();
        await core.ExecuteScriptAsync("window.testResult=null;chrome.webview.addEventListener('message',function listener(e){" +
            "if(e.data.id==='" + id + "'){window.testResult=e.data;chrome.webview.removeEventListener('message',listener);}});" +
            "chrome.webview.postMessage({v:1,id:'" + id + "',action:'" + action + "',args:" + args + "});");
        await Wait(core, "Boolean(window.testResult)");
        string result = await Read<string>(core, "testResult.data?.status ?? testResult.error?.code");
        if (result != expected) throw new InvalidOperationException(action + " gaf " + result + ", verwacht " + expected);
        Log(action + " " + result);
    }

    private static async Task CheckActions(Form window, CoreWebView2 core)
    {
        CheckProtocol();
        var fixture = Path.GetFullPath(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, @"..\..\Gegevens"));
        string target = File.ReadAllText(FixtureTargetFile);
        NextConfirmation = 6;
        await core.ExecuteScriptAsync("Array.from(document.querySelectorAll('main button')).find(el=>el.textContent==='Pauzeren').click()");
        await Wait(core, "writeNotice.startsWith('Pauze actief')");
        Log("Pauzeknop en native bevestiging");
        await SendAction(core, "automation.resume", "{}", "saved");
        await SendAction(core, "automation.pause", "{}", "saved");
        await SendAction(core, "task.report", "{}", "cancelled", 7);
        await SendAction(core, "task.report", "{}", "queued");
        await SendAction(core, "task.report", "{}", "duplicate");
        await SendAction(core, "task.duplicates", "{}", "queued");
        await SendAction(core, "task.storage", "{}", "queued");
        await SendAction(core, "task.hashes", "{}", "queued");
        await SendAction(core, "task.backup", "{}", "invalid_request", 0);
        await SendAction(core, "cloud.profile", "{}", "invalid_request", 0);
        await SendAction(core, "cloud.restore", "{}", "invalid_request", 0);
        await SendAction(core, "profile.online", "{path:'C:/Windows'}", "invalid_request", 0);
        await SendAction(core, "profile.online", "{}", "rejected", 0);
        await SendAction(core, "profile.offline", "{}", "rejected", 0);
        await SendAction(core, "profile.restore", "{}", "rejected", 0);
        await SendAction(core, "rule.approve", "{}", "invalid_request", 0);
        await SendAction(core, "rule.move", "{}", "invalid_request", 0);
        await SendAction(core, "task.organize", "{}", "invalid_request", 0);
        await SendAction(core, "task.integrity", "{}", "invalid_request", 0);
        await SendAction(core, "backup.restore", "{}", "invalid_request", 0);
        await SendAction(core, "batch.restore", "{}", "invalid_request", 0);
        await SendAction(core, "task.duplicates", "{path:'C:/Windows'}", "invalid_request", 0);
        await SendAction(core, "settings.save", "{key:'RapportIntervalDagen',before:30,value:500}", "invalid_request", 0);
        await SendAction(core, "settings.save", "{key:'AutomatischMedia',before:true,value:true}", "invalid_request", 0);
        await SendAction(core, "settings.save", "{key:'AutomatischMedia',before:true,value:false}", "saved");
        await SendAction(core, "settings.save", "{key:'RapportIntervalDagen',before:30,value:42}", "saved");
        await SendAction(core, "settings.save", "{key:'RapportIntervalDagen',before:30,value:43}", "rejected");
        await SendAction(core, "settings.save", "{key:'DuplicaatIntervalDagen',before:30,value:45}", "saved");
        await SendAction(core, "settings.save", "{key:'AutomatischeDuplicaatScan',before:false,value:true}", "saved");
        await SendAction(core, "settings.save", "{key:'Meldingen',before:false,value:true}", "saved");
        await SendAction(core, "settings.save", "{key:'Rapport',before:false,value:true}", "saved");
        await SendAction(core, "settings.save", "{key:'MinimumVrijMiB',before:2048,value:3000}", "saved");
        await SendAction(core, "rule.draft", "{title:'Test',source:0,target:'C:/Windows',pattern:'*.pdf',priority:10}", "rejected");
        await SendAction(core, "rule.draft", JsonConvert.SerializeObject(new { title = "Proef é", source = 0, target = target, pattern = "*.pdf", priority = 10 }), "saved");
        using (File.Open(Path.Combine(fixture, "instellingen.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
            await SendAction(core, "automation.resume", "{}", "busy");
        await SendAction(core, "automation.resume", "{}", "saved");
        await SendAction(core, "automation.stop", "{}", "saved");
        await core.ExecuteScriptAsync("location.hash='automatisering'");
        await Wait(core, "state.page[0]==='automatisering' && row(0)[0]===true && row(0)[1]===4");
        Log("Gedeelde snapshot toont pauze en vier behouden markers.");
        await core.ExecuteScriptAsync(@"(()=>{const q=document.querySelector('#jobs input');q.value='Rapport';
            q.dispatchEvent(new Event('input'));const filter=document.querySelector('#jobs select');
            filter.value='Gepauzeerd';filter.dispatchEvent(new Event('change'));
            window.scrollTo(0,200);positions.set(tabName(),[window.scrollX, window.scrollY,main.scrollTop,main.scrollLeft]);persistView();})()");
        int scrollBefore = await Read<int>(core, "window.scrollY");
        if (scrollBefore <= 0) throw new InvalidOperationException("Scrollproef heeft geen bereik.");
        core.Reload();
        await Task.Delay(750);
        await core.ExecuteScriptAsync("Object.defineProperty(document,'hidden',{value:false}); schedule(0)");
        await Wait(core, "state.page[0]==='automatisering' && row(0)[0]===true && row(0)[1]===4");
        if (!await Read<bool>(core, "document.querySelector('#jobs input').value==='Rapport' && document.querySelector('#jobs select').value==='Gepauzeerd'"))
            throw new InvalidOperationException("Zoekterm of filter verloren na herstart van document.");
        await Wait(core, "Math.abs(window.scrollY-" + scrollBefore + ")<=2");
        Log("Herstart UI behield zoekterm, filter, scrollpositie, pauze en wachtrij.");
        await core.ExecuteScriptAsync("location.hash='bestanden'");
        await Wait(core, "state.page[0]==='bestanden' && Boolean(row(0)[7])");
        string original = await Read<string>(core, "JSON.stringify({ruleid:row(0)[6],revision:row(0)[7],summary:row(0)[8],enabled:true})");
        await SendAction(core, "rule.toggle", "{ruleid:'../regel',revision:'x',summary:'Test',enabled:true}", "invalid_request", 0);
        NextConfirmation = 6;
        await core.ExecuteScriptAsync("Array.from(document.querySelectorAll('#rules button')).find(el=>el.textContent==='Goedkeuren').click()");
        await Wait(core, "writeNotice.startsWith('Regel goedgekeurd') && row(0)[9]===true");
        await SendAction(core, "rule.toggle", original, "rejected");
        string mediaQueue = Path.Combine(fixture, @"wachtrij\Organiseren.json");
        File.WriteAllText(mediaQueue, "{}");
        await SendAction(core, "automation.resume", "{}", "saved");
        await SendAction(core, "automation.pause", "{}", "saved");
        File.Delete(mediaQueue);
        string trialProfile = Path.Combine(fixture, "profiel.json");
        File.WriteAllText(trialProfile, "{\"Modus\":\"Online\"}");
        await SendAction(core, "automation.resume", "{}", "rejected");
        File.Delete(trialProfile);
        await SendAction(core, "automation.resume", "{}", "saved");
        await SendAction(core, "automation.pause", "{}", "saved");
        Log("Hervatten met een goedgekeurde regel en mediawachtrij, en de blokkade voor het onlineprofiel gecontroleerd.");
        NextConfirmation = 6;
        await core.ExecuteScriptAsync("Array.from(document.querySelectorAll('#rules button')).find(el=>el.textContent==='Uitschakelen').click()");
        await Wait(core, "writeNotice==='Regel uitgeschakeld.' && row(0)[9]===false");
        Log("Regelgoedkeuring, uitschakelen, verouderde revisie en padmanipulatie gecontroleerd.");
        await core.ExecuteScriptAsync("location.hash='backup'");
        await Wait(core, "state.page[0]==='backup' && Boolean(section(4).rows?.[0]?.[4])");
        string batch = await Read<string>(core, "JSON.stringify({batchid:section(4).rows[0][3],revision:section(4).rows[0][4]})");
        await SendAction(core, "batch.restore", "{batchid:'../test',revision:'x'}", "invalid_request", 0);
        NextConfirmation = 6;
        await core.ExecuteScriptAsync("Array.from(document.querySelectorAll('#batches button')).find(el=>el.textContent==='Batch terugzetten').click()");
        await Wait(core, "writeNotice.startsWith('1 bestanden hersteld')");
        string restored = Path.Combine(Path.GetDirectoryName(Path.GetDirectoryName(target)), @"Bestanden\Downloads\rollback-synthetisch.pdf");
        if (File.ReadAllText(restored) != "synthetische batchinhoud" || File.Exists(Path.Combine(target, "rollback-synthetisch.pdf")))
            throw new InvalidOperationException("Batchherstel heeft de synthetische bron niet teruggezet.");
        await SendAction(core, "batch.restore", batch, "rejected");
        Log("Batchherstel en weigering van een verouderd batchjournaal gecontroleerd.");
        await core.ExecuteScriptAsync("location.hash='bestanden';state.tab='voorstellen';schedule(0)");
        await Wait(core, "state.page[0]==='bestanden' && Boolean(section(0).rows?.some(entry=>entry[0]==='a.pdf' && entry[5]))");
        string revision = await Read<string>(core, "section(0).rows.find(entry=>entry[0]==='a.pdf')[5]");
        string move = JsonConvert.SerializeObject(new { source = 0, name = "a.pdf", target = target, revision = revision });
        await SendAction(core, "file.move", move, "rejected");
        await SendAction(core, "automation.resume", "{}", "saved");
        await SendAction(core, "file.move", JsonConvert.SerializeObject(new { source = 0, name = "../a.pdf", target = target, revision = revision }), "invalid_request", 0);
        await SendAction(core, "file.move", JsonConvert.SerializeObject(new { source = 0, name = "a.pdf", target = target, revision = new String('0',64) }), "rejected");
        await SendAction(core, "file.move", move, "saved");
        if (File.ReadAllText(Path.Combine(target,"a.pdf")) != "synthetische scaninhoud")
            throw new InvalidOperationException("Eenmalige indeling gaf geen geverifieerde inhoud.");
        Log("Eenmalige indeling, pauze, gewijzigde digest en padmanipulatie gecontroleerd.");
        await Wait(core, "row(1)[0]===1 && Boolean(row(1)[2])");
        string mediaRevision = await Read<string>(core, "row(1)[2]");
        await SendAction(core, "media.organize", JsonConvert.SerializeObject(new { count = 2, revision = mediaRevision }), "rejected");
        await SendAction(core, "media.organize", JsonConvert.SerializeObject(new { count = 1, revision = mediaRevision }), "saved");
        string mediaFile = Path.Combine(Path.GetDirectoryName(target), @"Inbox\Downloads\Media\media-synthetisch.mp4");
        if (File.ReadAllText(mediaFile) != "synthetische media-inhoud")
            throw new InvalidOperationException("Mediavoorstel gaf geen geverifieerde inhoud.");
        Log("Mediavoorstel, afwijkende selectie en media-indeling gecontroleerd.");
        await SendAction(core, "cloud.backup", "{free:0}", "invalid_request", 0);
        await SendAction(core, "cloud.backup", "{free:100}", "rejected");
        await SendAction(core, "cloud.integrity", "{}", "rejected");
        File.WriteAllText(Path.Combine(fixture,"profiel.json"), "{\"Modus\":\"Online\",\"Proef\":false}");
        File.WriteAllText(Path.Combine(fixture,"OneDrive-goedkeuring.json"), JsonConvert.SerializeObject(new {
            Bronnen = new[] { target }, Extensies = new[] { ".txt" },
            MaximumBytes = 1048576, DoelRelatief = "PC Organisation Manager Back-up", PersoonlijkeKopieActief = true
        }));
        await SendAction(core, "cloud.backup", "{free:100}", "queued");
        await SendAction(core, "cloud.backup", "{free:100}", "duplicate");
        await SendAction(core, "cloud.integrity", "{}", "queued");
        await SendAction(core, "cloud.integrity", "{}", "duplicate");
        if (!File.Exists(Path.Combine(fixture, @"wachtrij\OneDrive.json")) ||
            !File.Exists(Path.Combine(fixture, @"wachtrij\Integriteit.json")))
            throw new InvalidOperationException("Cloudaanvragen ontbreken in de gedeelde planner.");
        Log("Cloudwachtrij, verse quota en afwijzing bij offlineprofiel gecontroleerd.");
        await core.ExecuteScriptAsync("location.hash='backup';schedule(0)");
        await Wait(core, "state.page[0]==='backup' && row(6)[0]===true && Boolean(row(3)[4])");
        string versionRef = await Read<string>(core, "row(3)[4]");
        string destination = Path.Combine(target,"versie-terug.txt");
        string versionMove = JsonConvert.SerializeObject(new { reference = versionRef, target = destination });
        await SendAction(core, "version.restore", JsonConvert.SerializeObject(new { reference = "../versie.json", target = destination }), "invalid_request", 0);
        await SendAction(core, "version.restore", versionMove, "saved");
        if (File.ReadAllText(destination) != "synthetische herstelversie") throw new InvalidOperationException("Versieherstel gaf een ander bestand.");
        await SendAction(core, "version.restore", versionMove, "rejected");
        Log("Versieherstel, padmanipulatie en bestaand doel gecontroleerd.");
        await CheckResources(core);
        await CheckRendererFailure(window, core);
    }

    private static async Task CheckResources(CoreWebView2 core)
    {
        await core.ExecuteScriptAsync("window.testResource='pending';const probe=new Image();probe.onload=()=>window.testResource='loaded';probe.onerror=()=>window.testResource='blocked';probe.src='/unlisted.png';");
        await Wait(core, "window.testResource==='blocked'");
        bool popupBlocked = false;
        EventHandler<CoreWebView2NewWindowRequestedEventArgs> popup = (s, e) => popupBlocked = e.Handled;
        core.NewWindowRequested += popup;
        try { await core.ExecuteScriptAsync("window.open('/index.html','_blank');"); await Task.Delay(250); }
        finally { core.NewWindowRequested -= popup; }
        if (!popupBlocked) throw new InvalidOperationException("Pop-upbescherming niet aangetoond.");
        await core.ExecuteScriptAsync("window.testFrame=document.createElement('iframe');testFrame.src='/index.html';document.body.append(testFrame);");
        await Task.Delay(200);
        bool noFrame = await Read<bool>(core, "(()=>{try{return testFrame.contentWindow.location.href!==location.origin+'/index.html'}catch{return true}})()");
        await core.ExecuteScriptAsync("testFrame.remove()");
        if (!noFrame) throw new InvalidOperationException("Frame niet geblokkeerd.");
        Log("Onbekende asset, pop-up en frame geweigerd");
        var download = new TaskCompletionSource<bool>();
        EventHandler<CoreWebView2DownloadStartingEventArgs> onDownload = (s, e) => download.TrySetResult(e.Cancel && e.Handled);
        core.DownloadStarting += onDownload;
        try
        {
            await core.ExecuteScriptAsync("(()=>{const a=document.createElement('a');a.href='/style.css';a.download='native-test.css';document.body.append(a);a.click();a.remove()})()");
            if (await Task.WhenAny(download.Task, Task.Delay(3000)) != download.Task || !await download.Task)
                throw new InvalidOperationException("Downloadbescherming niet aangetoond.");
        }
        finally { core.DownloadStarting -= onDownload; }
        Log("Download van gebundelde testbron geblokkeerd voor wegschrijven");
    }

    private static async Task CheckAccessibility(CoreWebView2 core)
    {
        await core.CallDevToolsProtocolMethodAsync("Emulation.setEmulatedMedia", "{\"features\":[{\"name\":\"forced-colors\",\"value\":\"active\"}]}");
        if (!await Read<bool>(core, "matchMedia('(forced-colors: active)').matches && document.querySelector('main h1').getBoundingClientRect().width>0"))
            throw new InvalidOperationException("Hoogcontrast-emulatie mislukt.");
        await core.ExecuteScriptAsync("document.querySelector('.skip').focus()");
        await core.CallDevToolsProtocolMethodAsync("Input.dispatchKeyEvent", "{\"type\":\"keyDown\",\"key\":\"Enter\",\"code\":\"Enter\",\"windowsVirtualKeyCode\":13}");
        await core.CallDevToolsProtocolMethodAsync("Input.dispatchKeyEvent", "{\"type\":\"keyUp\",\"key\":\"Enter\",\"code\":\"Enter\",\"windowsVirtualKeyCode\":13}");
        await Wait(core, "document.activeElement?.id==='content'");
        Log("Hoogcontrast-emulatie en toetsenbordactivering van springlink");
        await core.CallDevToolsProtocolMethodAsync("Emulation.setEmulatedMedia", "{\"features\":[]}");
    }

    private static async Task CheckRendererFailure(Form window, CoreWebView2 core)
    {
        var candidates = await core.Environment.GetProcessExtendedInfosAsync();
        var testRenderer = candidates.Single(info => info.ProcessInfo.Kind == CoreWebView2ProcessKind.Renderer &&
            info.AssociatedFrameInfos.Any(frame => frame.FrameKind == CoreWebView2FrameKind.MainFrame &&
                ManagerWindow.IsDocument(frame.Source))).ProcessInfo;
        bool rendererFailed = false;
        core.ProcessFailed += (s, e) => rendererFailed = e.ProcessFailedKind == CoreWebView2ProcessFailedKind.RenderProcessExited;
        window.FormClosed += (s, e) =>
        {
            if (rendererFailed) Log("GEREED inclusief afhandeling van uitgevallen testrenderer");
        };
        // The build runs in an isolated WebView2 profile. Target only its renderer child.
        using (var process = Process.GetProcessById(testRenderer.ProcessId))
        {
            if (!String.Equals(process.ProcessName, "msedgewebview2", StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("Geen WebView2-testrenderer.");
            process.Kill();
        }
        await Task.Delay(4000);
        if (!window.IsDisposed) throw new InvalidOperationException("De host bood geen terugval na rendereruitval.");
    }

    private static async Task Capture(CoreWebView2 core, string label)
    {
        string path = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, label + ".png");
        using (var output = File.Create(path))
            await core.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png, output);
    }

    private static void CheckProtocol()
    {
        const string request = "{\"v\":1,\"id\":\"6200c03e-54d8-4a14-866e-5c0afec366e4\",\"action\":\"overview.read\",\"args\":{}}";
        if (ReadBridge.Parse(request) == null) throw new InvalidOperationException("Geldig protocol geweigerd.");
        var invalid = new[]
        {
            request.Replace("\"v\":1", "\"v\":1,\"v\":1"),
            request.Replace("\"v\":1", "\"v\":\"1\""),
            request.Replace("overview.read", "automation.enqueue"),
            request.Replace("\"args\":{}", "\"args\":{\"path\":\"bestand\"}"),
            request.Replace("\"args\":{}", "\"args\":{\"cursor\":\"1234\"}"),
            request.Replace("\"args\":{}", "\"args\":[]"),
            request.Insert(request.Length - 1, ","),
            new string(' ', 16385) + request
        };
        if (invalid.Any(value => ReadBridge.Parse(value) != null))
            throw new InvalidOperationException("Ongeldig protocol geaccepteerd.");
        Log("Schema: dubbele sleutel, verkeerde typen, mutatie, extra veld, cursor, komma en 16 KiB-limiet");
    }

    private static Dictionary<int, double> Cpu(CoreWebView2 core, out long working, out long privateBytes)
    {
        var ids = core.Environment.GetProcessInfos().Select(info => info.ProcessId).ToList();
        using (var host = Process.GetCurrentProcess()) ids.Add(host.Id);
        var times = new Dictionary<int, double>();
        working = 0;
        privateBytes = 0;
        foreach (int id in ids.Distinct())
        {
            try
            {
                using (var process = Process.GetProcessById(id))
                {
                    times[id] = process.TotalProcessorTime.TotalMilliseconds;
                    working += process.WorkingSet64;
                    privateBytes += process.PrivateMemorySize64;
                }
            }
            catch (ArgumentException) { }
            catch (InvalidOperationException) { }
        }
        return times;
    }

    private static async Task Measure(CoreWebView2 core)
    {
        const double MiB = 1048576d;
        long work, memory;
        await core.ExecuteScriptAsync("clearTimeout(timer)");
        var start = Cpu(core, out work, out memory);
        var interval = Stopwatch.StartNew();
        await Task.Delay(5000);
        var end = Cpu(core, out work, out memory);
        double cpu = end.Where(item => start.ContainsKey(item.Key)).Sum(item => item.Value - start[item.Key]);
        Log(String.Format(CultureInfo.InvariantCulture,
            "Rust {0:F2} s: CPU {1:F2}% van een logische core; {2} processen; working set {3:F1} MiB; private bytes {4:F1} MiB",
            interval.Elapsed.TotalSeconds, 100 * cpu / interval.Elapsed.TotalMilliseconds, end.Count, work / MiB, memory / MiB));
    }
}
