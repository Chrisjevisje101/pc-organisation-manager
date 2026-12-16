using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

internal sealed class ReadRequest
{
    internal int Version;
    internal string Id, Action, Cursor;
    internal JObject WriteArgs;
}

internal sealed class ReadBridge
{
    private const int PageSize = 100;
    private const int WorkerLimit = 1024 * 1024;
    private static readonly JsonLoadSettings LoadSettings = new JsonLoadSettings { DuplicatePropertyNameHandling = DuplicatePropertyNameHandling.Error };
    private static readonly Regex Id = new Regex(@"\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z", RegexOptions.CultureInvariant);
    // The request grammar admits one flat argument object and standard JSON scalars.
    private const string Space = @"[ \t\n\r]*";
    private const string Scalar = @"""(?:[^""\\\x00-\x1f]|\\(?:[""\\/bfnrt]|u[0-9a-fA-F]{4}))*""|(?:0|[1-9][0-9]{0,8})|true|false";
    private const string Key = "\"[a-z]+\"" + Space + ":" + Space;
    private const string Argument = Key + "(?:" + Scalar + ")" + Space;
    private const string Member = Key + "(?:" + Scalar + "|\\{" + Space +
        "(?:" + Argument + "(?:," + Space + Argument + "){0,4})?\\})" + Space;
    private static readonly Regex RequestGrammar = new Regex(
        "\\A" + Space + "\\{" + Space + Member + "(?:," + Space + Member + "){3}\\}" + Space + "\\z",
        RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(50));
    internal static readonly Dictionary<string, string> Confirmations = new Dictionary<string, string>(StringComparer.Ordinal)
    {
        { "automation.pause", "Automatisering pauzeren? Een lopende bewerking stopt op een veilige grens." },
        { "automation.stop", "De veilige noodstop aanvragen? Lopend werk stopt op een veilige grens en de planner blijft gepauzeerd." },
        { "automation.resume", "Automatisering hervatten? Goedgekeurde regels en de ingestelde automatische media-indeling kunnen bestanden verplaatsen. Hervatten in het onlineprofiel wacht op vrijgave." },
        { "task.report", "Een lokaal maandrapport aanvragen?" },
        { "task.duplicates", "De lokale duplicaatcontrole aanvragen? Dit kan enige tijd duren." },
        { "task.storage", "De lokale opslag- en archiefscan aanvragen?" },
        { "task.hashes", "Alle kandidaatbestanden opnieuw lokaal hashen? Dit kan enige tijd duren." },
        { "settings.save", "Deze gedeelde Manager-instelling toepassen?" },
        { "rule.draft", "Dit regelconcept opslaan? Het concept blijft uitgeschakeld." },
        { "rule.toggle", "Wil je de volgende regel wijzigen?" },
        { "batch.restore", "Wil je deze batch terugzetten? De back-ups blijven behouden." },
        { "file.move", "Wil je dit bestand eenmalig indelen? Er wordt eerst een geverifieerde back-up gemaakt." },
        { "media.organize", "Wil je dit gecontroleerde mediavoorstel uitvoeren? Er wordt eerst per bestand een back-up gemaakt." },
        { "cloud.backup", "Wil je één back-uppoging aanvragen voor de eerder goedgekeurde mappen? OneDrive kan deze bestanden synchroniseren." },
        { "cloud.integrity", "Wil je de bestaande lokale versies en herstelverwijzingen op integriteit controleren?" },
        { "version.restore", "Wil je deze versie herstellen naar een nieuw bestand?" }
    };
    private static readonly Dictionary<string, string> ProfileActions = new Dictionary<string, string>(StringComparer.Ordinal)
    { { "profile.online", "Online" }, { "profile.offline", "Offline" }, { "profile.restore", "Herstel" } };
    internal static bool IsProfileAction(string action) { return ProfileActions.ContainsKey(action); }
    private static readonly Dictionary<string, int[]> NumericSettings = new Dictionary<string, int[]>(StringComparer.Ordinal)
    {
        { "RapportIntervalDagen", new[] { 1, 365 } }, { "DuplicaatIntervalDagen", new[] { 1, 365 } },
        { "MinimumVrijMiB", new[] { 100, 1048576 } }
    };
    private static readonly HashSet<string> BooleanSettings = new HashSet<string>(StringComparer.Ordinal)
    { "AutomatischeDuplicaatScan", "AutomatischMedia", "Rapport", "Meldingen" };

    private static bool BoundedString(JToken token, int max)
    {
        return token != null && token.Type == JTokenType.String && !String.IsNullOrWhiteSpace((string)token) &&
            ((string)token).Length <= max && !((string)token).Any(Char.IsControl);
    }

    private static bool Between(JToken token, int min, int max)
    {
        return token != null && token.Type == JTokenType.Integer && (long)token >= min && (long)token <= max;
    }

    private static bool WriteSchema(string action, JObject args)
    {
        if (action == "version.restore")
            return HasKeys(args, "reference", "target") &&
                BoundedString(args["reference"], 134) && Regex.IsMatch((string)args["reference"], @"\A[a-f0-9]{64}-[a-f0-9]{64}\.json\z") &&
                BoundedString(args["target"], 240) && Regex.IsMatch((string)args["target"], @"\A[A-Za-z]:\\[^:*?""<>|]+\z") &&
                !Regex.IsMatch((string)args["target"], @"\\\.{1,2}(?:\\|\z)|[. ]\z");
        if (action == "cloud.backup") return HasKeys(args, "free") && Between(args["free"], 1, 100000000);
        if (action == "media.organize")
            return HasKeys(args, "count", "revision") && Between(args["count"], 1, 100) &&
                BoundedString(args["revision"], 64) && Regex.IsMatch((string)args["revision"], @"\A[a-f0-9]{64}\z");
        if (action == "file.move")
            return HasKeys(args, "source", "name", "target", "revision") && Between(args["source"], 0, 1) &&
                BoundedString(args["name"], 160) && !Regex.IsMatch((string)args["name"], @"[\\/:*?""<>|]|[. ]\z") &&
                BoundedString(args["target"], 240) && Regex.IsMatch((string)args["target"], @"\A[A-Za-z]:\\[^:*?""<>|]+\z") &&
                !Regex.IsMatch((string)args["target"], @"\\\.{1,2}(?:\\|\z)") &&
                BoundedString(args["revision"], 64) && Regex.IsMatch((string)args["revision"], @"\A[a-f0-9]{64}\z");
        if (action == "batch.restore")
            return HasKeys(args, "batchid", "revision") &&
                BoundedString(args["batchid"], 32) && Regex.IsMatch((string)args["batchid"], @"\A[a-f0-9]{32}\z") &&
                BoundedString(args["revision"], 64) && Regex.IsMatch((string)args["revision"], @"\A[a-f0-9]{64}\z");
        if (action == "rule.toggle")
            return HasKeys(args, "ruleid", "revision", "summary", "enabled") &&
                BoundedString(args["ruleid"], 32) && Regex.IsMatch((string)args["ruleid"], @"\A[a-f0-9]{32}\z") &&
                BoundedString(args["revision"], 64) && Regex.IsMatch((string)args["revision"], @"\A[a-f0-9]{64}\z") &&
                BoundedString(args["summary"], 300) && args["enabled"].Type == JTokenType.Boolean;
        if (action == "rule.draft")
            return HasKeys(args, "title", "source", "target", "pattern", "priority") &&
                BoundedString(args["title"], 120) && BoundedString(args["target"], 240) &&
                BoundedString(args["pattern"], 128) && Between(args["source"], 0, 1) && Between(args["priority"], 1, 1000);
        if (action != "settings.save") return args.Count == 0;
        if (!HasKeys(args, "key", "before", "value") || !BoundedString(args["key"], 32)) return false;
        string key = (string)args["key"];
        int[] limits;
        if (NumericSettings.TryGetValue(key, out limits))
            return Between(args["before"], limits[0], limits[1]) && Between(args["value"], limits[0], limits[1]);
        return BooleanSettings.Contains(key) && args["before"].Type == JTokenType.Boolean && args["value"].Type == JTokenType.Boolean &&
            (key != "AutomatischMedia" || !(bool)args["value"]);
    }

    // Columns per section: bounded text, nonnegative number, signed number, boolean, ISO date, or display value.
    private static readonly Dictionary<string, string[]> Layout = new Dictionary<string, string[]>(StringComparer.Ordinal)
    {
        { "overview.read", new[] { "pnnp", "tnn", "bnn", "ttddd", "tt" } },
        { "automation.status", new[] { "bnn", "ttddd", "ttdds" } },
        { "files.rules.manage", new[] { "ttttnttttb", "td" } },
        { "files.candidates.move", new[] { "ttnttt", "nnt", "ttn" } },
        { "duplicates.read", new[] { "nnnn", "tnnnt" } },
        { "cloud.evidence", new[] { "ttnbdtb", "nnnnnn", "ttdt", "bbb" } },
        { "backup.restore.options", new[] { "nnn", "nnnnnn", "nt", "tdttt", "dtttt", "bb", "bb", "b" } },
        { "reports.read", new[] { "dttt", "tdn" } },
        { "diagnostics.read", new[] { "pnnp", "ttdds", "bnn", "dttt", "ttv" } },
        { "settings.read", new[] { "tvt", "tvt" } }
    };
    private static readonly HashSet<string> Statuses = new HashSet<string>(StringComparer.Ordinal)
    { "current", "recorded", "unconfirmed", "missing", "stale", "partial", "error" };

    private sealed class Snapshot
    {
        internal JArray Sections;
        internal string Cursor;
        internal int[] Offsets;
        internal DateTime Until;
    }

    private readonly Dictionary<string, Snapshot> snapshots = new Dictionary<string, Snapshot>(StringComparer.Ordinal);
    private readonly SemaphoreSlim reader = new SemaphoreSlim(1);

    internal static ReadRequest Parse(string json)
    {
        if (json == null || json.Length > 16384 || Encoding.UTF8.GetByteCount(json) > 16384) return null;
        try
        {
            if (!RequestGrammar.IsMatch(json)) return null;
            var value = ParseObject(json, 8);
            if (!HasKeys(value, "v", "id", "action", "args") ||
                value["v"].Type != JTokenType.Integer || value["id"].Type != JTokenType.String ||
                value["action"].Type != JTokenType.String || !(value["args"] is JObject)) return null;
            string id = (string)value["id"];
            string action = (string)value["action"];
            if (!Id.IsMatch(id) || !Between(value["v"], 1, 999999999)) return null;
            var args = (JObject)value["args"];
            if (Confirmations.ContainsKey(action) || IsProfileAction(action))
                return WriteSchema(action, args) ? new ReadRequest { Version = (int)value["v"], Id = id, Action = action, WriteArgs = args } : null;
            if (action != "bridge.ready" && !Layout.ContainsKey(action)) return null;
            string cursor = null;
            if (args.Count > 0)
            {
                if (action == "bridge.ready" || !HasKeys(args, "cursor") || args["cursor"].Type != JTokenType.String) return null;
                cursor = (string)args["cursor"];
                if (!Regex.IsMatch(cursor, @"\A[a-f0-9]{32}\z")) return null;
            }
            return new ReadRequest { Version = (int)value["v"], Id = id, Action = action, Cursor = cursor };
        }
        catch (JsonException) { return null; }
        catch (RegexMatchTimeoutException) { return null; }
    }

    internal static string Error(string id, string code, string message)
    {
        return JsonConvert.SerializeObject(new { v = 1, id = id, ok = false, error = new { code = code, message = message } });
    }

    internal static string Correlate(string json)
    {
        if (json == null || json.Length > 16384) return null;
        try
        {
            var id = ParseObject(json, 8)["id"];
            return id != null && id.Type == JTokenType.String && Id.IsMatch((string)id) ? (string)id : null;
        }
        catch (JsonException) { return null; }
    }

    internal async Task<string> ReadAsync(ReadRequest request, CancellationToken lifetime)
    {
        if (!reader.Wait(0)) return Error(request.Id, "busy", "Een leesverzoek wordt nog verwerkt.");
        try
        {
            Snapshot snapshot;
            if (request.Cursor == null)
            {
                snapshots.Remove(request.Action);
                var sections = await Task.Run(() => ReadWorker(request.Action, lifetime), lifetime);
                snapshot = new Snapshot { Sections = sections, Offsets = new int[sections.Count], Until = DateTime.UtcNow.AddMinutes(2) };
            }
            else if (!snapshots.TryGetValue(request.Action, out snapshot) || snapshot.Cursor != request.Cursor || snapshot.Until <= DateTime.UtcNow)
                return Error(request.Id, "stale", "Deze resultaatpagina is verlopen. Vernieuw de gegevens.");

            var page = new JArray();
            var sourceRows = new List<JArray>();
            var pageRows = new List<JArray>();
            foreach (JObject section in snapshot.Sections)
            {
                sourceRows.Add((JArray)section["rows"]);
                var rows = new JArray();
                pageRows.Add(rows);
                page.Add(new JObject
                {
                    { "status", section["status"].DeepClone() },
                    { "sampledAt", section["sampledAt"].DeepClone() },
                    { "rows", rows }
                });
            }
            int remaining = PageSize;
            while (remaining > 0)
            {
                int before = remaining;
                for (int i = 0; i < sourceRows.Count && remaining > 0; i++)
                {
                    if (snapshot.Offsets[i] >= sourceRows[i].Count) continue;
                    pageRows[i].Add(sourceRows[i][snapshot.Offsets[i]++].DeepClone());
                    remaining--;
                }
                if (before == remaining) break;
            }
            snapshot.Cursor = snapshot.Offsets.Where((offset, index) => offset < sourceRows[index].Count).Any()
                ? Guid.NewGuid().ToString("N") : null;
            if (snapshot.Cursor == null) snapshots.Remove(request.Action);
            else snapshots[request.Action] = snapshot;
            return JsonConvert.SerializeObject(new { v = 1, id = request.Id, ok = true, data = new { sections = page, cursor = snapshot.Cursor } });
        }
        catch (OperationCanceledException)
        {
            return Error(request.Id, lifetime.IsCancellationRequested ? "interrupted" : "timeout", "De gegevensbron reageerde niet op tijd.");
        }
        catch (Exception ex)
        {
#if NATIVE_CHECKS
            NativeChecks.Log("Leesadapter " + request.Action + ": " + ex.GetType().Name + " " + ex.Message);
#else
            GC.KeepAlive(ex);
#endif
            return Error(request.Id, "unavailable", "De lokale leesadapter of de gegevensbron is niet beschikbaar.");
        }
        finally { reader.Release(); }
    }

    internal async Task<string> WriteAsync(ReadRequest request, CancellationToken lifetime)
    {
        try
        {
            var input = new { id = request.Id, action = request.Action, args = request.WriteArgs };
            string raw = await Task.Run(() => RunWorker("Write-ManagerData.ps1", input, lifetime), lifetime);
            var result = ParseObject(raw, 4);
            if (!HasKeys(result, "status", "message") || !BoundedString(result["message"], 300) ||
                !BoundedString(result["status"], 16)) throw new IOException("Unknown worker response");
            string status = (string)result["status"], message = (string)result["message"];
            if (status == "saved" || status == "queued" || status == "duplicate")
                return JsonConvert.SerializeObject(new { v = 1, id = request.Id, ok = true, data = new { status = status, message = message } });
            if (status == "busy" || status == "rejected" || status == "unknown") return Error(request.Id, status, message);
        }
        catch (Exception ex)
        {
#if NATIVE_CHECKS
            NativeChecks.Log("Schrijfadapter " + request.Action + ": " + ex.GetType().Name + " " + ex.Message);
#else
            GC.KeepAlive(ex);
#endif
        }
        return Error(request.Id, "unknown", "Uitkomst onbekend. Vernieuw de gegevens en controleer de status vóór een nieuwe aanvraag.");
    }

    internal async Task<string> WriteProfileAsync(ReadRequest request)
    {
        try
        {
            string action = ProfileActions[request.Action];
            string script = Path.GetFullPath(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,
                @"..\..\Profielhelper\Start-Profielaanvraag.ps1"));
            if (!File.Exists(script)) return Error(request.Id, "rejected", "De profielbediening is nog niet vrijgegeven.");
            CheckPlainPath(script);
            string executable = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            var start = new ProcessStartInfo(executable,
                "-NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File \"" + script + "\" -Operational -Action " + action)
            { WorkingDirectory = Path.GetDirectoryName(script), UseShellExecute = false, CreateNoWindow = true };
            start.EnvironmentVariables["PSModulePath"] = Path.Combine(Path.GetDirectoryName(executable), "Modules");
            int code = await Task.Run(() => {
                using (Process process = Process.Start(start))
                {
                    // UAC and the helper own their lifetimes even when the renderer exits.
                    process.WaitForExit();
                    return process.ExitCode;
                }
            });
            if (code == 0) return JsonConvert.SerializeObject(new { v = 1, id = request.Id, ok = true,
                data = new { status = "saved", message = "Profielwijziging bevestigd." } });
            if (code == 10) return Error(request.Id, "cancelled", "Profielaanvraag geannuleerd.");
            if (code == 11) return Error(request.Id, "rejected", "De beschermde profielbediening is nog niet vrijgegeven.");
            if (code == 12) return Error(request.Id, "busy", "Er wordt al een profielaanvraag verwerkt.");
        }
        catch (Exception ex) { GC.KeepAlive(ex); }
        return Error(request.Id, "unknown", "Profieluitkomst onbekend. Controleer het profiel vóór je een nieuwe aanvraag doet.");
    }

    private static async Task<JArray> ReadWorker(string action, CancellationToken lifetime)
    {
        string output = await RunWorker("Read-ManagerData.ps1", new { action = action }, lifetime);
        return ValidateSections(action, ParseObject(output, 8));
    }

    private static async Task<string> RunWorker(string worker, object input, CancellationToken lifetime)
    {
        string script = Path.GetFullPath(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "..", worker));
        string executable = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        var start = new ProcessStartInfo(executable, "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File \"" + script + "\"")
        {
            WorkingDirectory = Path.GetDirectoryName(script), UseShellExecute = false, CreateNoWindow = true,
            RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8
        };
        start.EnvironmentVariables["PSModulePath"] = Path.Combine(Path.GetDirectoryName(executable), "Modules");
        CheckPlainPath(script);
        CheckPlainPath(Path.GetFullPath(Path.Combine(Path.GetDirectoryName(script), @"..\Modules\VeiligeActies.ps1")));
        using (var limit = CancellationTokenSource.CreateLinkedTokenSource(lifetime))
        using (var process = new Process { StartInfo = start, EnableRaisingEvents = true })
        {
            var exited = new TaskCompletionSource<bool>();
            process.Exited += (s, e) => exited.TrySetResult(true);
            limit.CancelAfter(TimeSpan.FromSeconds(15));
            process.Start();
            using (limit.Token.Register(() => { try { process.Kill(); } catch (InvalidOperationException) { } catch (System.ComponentModel.Win32Exception) { } }))
            {
                Task<string> output = ReadBounded(process.StandardOutput, WorkerLimit, limit);
                Task<string> errors = ReadBounded(process.StandardError, 8192, limit);
                string payload = JsonConvert.SerializeObject(input, new JsonSerializerSettings { StringEscapeHandling = StringEscapeHandling.EscapeNonAscii });
                await process.StandardInput.WriteLineAsync(payload).ConfigureAwait(false);
                process.StandardInput.Close();
                await Task.WhenAll(output, errors, exited.Task).ConfigureAwait(false);
                limit.Token.ThrowIfCancellationRequested();
                if (process.ExitCode != 0 || !String.IsNullOrWhiteSpace(errors.Result)) throw new IOException("Worker failed");
                return output.Result;
            }
        }
    }

    private static async Task<string> ReadBounded(StreamReader stream, int maximum, CancellationTokenSource limit)
    {
        var buffer = new char[4096];
        var result = new StringBuilder();
        int count;
        while ((count = await stream.ReadAsync(buffer, 0, buffer.Length).ConfigureAwait(false)) != 0)
        {
            if (result.Length + count > maximum)
            {
                limit.Cancel();
                throw new IOException("Worker output exceeded limit");
            }
            result.Append(buffer, 0, count);
        }
        return result.ToString();
    }

    private static JArray ValidateSections(string action, JObject value)
    {
        string[] columns = Layout[action];
        var sections = value["sections"] as JArray;
        if (!HasKeys(value, "sections") || sections == null || sections.Count != columns.Length) throw new JsonException("Ongeldige secties");
        for (int i = 0; i < columns.Length; i++)
        {
            var section = sections[i] as JObject;
            if (!HasKeys(section, "status", "sampledAt", "rows") || section["status"].Type != JTokenType.String ||
                !Statuses.Contains((string)section["status"])) throw new JsonException();
            if (!ValidCell(section["sampledAt"], 'd')) throw new JsonException("Ongeldige brontijd " + i);
            var rows = section["rows"] as JArray;
            if (rows == null || rows.Count > 400) throw new JsonException();
            foreach (var item in rows)
            {
                var row = item as JArray;
                if (row == null || row.Count != columns[i].Length) throw new JsonException("Ongeldige rijbreedte " + i);
                for (int j = 0; j < row.Count; j++)
                    if (!ValidCell(row[j], columns[i][j])) throw new JsonException("Ongeldig celtype " + i + "/" + j);
            }
        }
        return sections;
    }

    private static bool ValidCell(JToken cell, char type)
    {
        if (cell.Type == JTokenType.Null) return true;
        if (cell.Type == JTokenType.String)
        {
            string text = (string)cell;
            DateTimeOffset parsed;
            if (type == 'd') return DateTimeOffset.TryParseExact(text, "o", CultureInfo.InvariantCulture, DateTimeStyles.None, out parsed);
            return (type == 't' || type == 'v') && text.Length <= 320;
        }
        if (cell.Type == JTokenType.Boolean) return type == 'b' || type == 'v';
        if (cell.Type != JTokenType.Integer && cell.Type != JTokenType.Float) return false;
        double number = (double)cell;
        if (type == 'p') return number >= 0 && number <= 100;
        if (type == 'n') return number >= 0 && number <= 9007199254740991d;
        return (type == 's' || type == 'v') && Math.Abs(number) <= 9007199254740991d;
    }

    private static JObject ParseObject(string json, int depth)
    {
        using (var input = new JsonTextReader(new StringReader(json)) { DateParseHandling = DateParseHandling.None, MaxDepth = depth })
        {
            var result = JObject.Load(input, LoadSettings);
            if (input.Read()) throw new JsonException();
            return result;
        }
    }

    private static bool HasKeys(JObject obj, params string[] keys)
    {
        return obj != null && obj.Count == keys.Length && keys.All(key => obj.Property(key) != null);
    }

    internal static void CheckPlainPath(string path)
    {
        string root = Path.GetPathRoot(path);
        string current = root;
        foreach (var name in path.Substring(root.Length).Split(Path.DirectorySeparatorChar))
        {
            current = Path.Combine(current, name);
            try
            {
                if ((File.GetAttributes(current) & FileAttributes.ReparsePoint) != 0) throw new IOException("Reparse point denied");
            }
            catch (FileNotFoundException) { }
            catch (DirectoryNotFoundException) { }
        }
    }
}
