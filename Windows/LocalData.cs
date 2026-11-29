using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace XiyanDesktopPet;

internal record Motion(double TurnInterval, double Strength, bool Bell)
{
    internal static readonly Motion Quiet = new(2.10, 0.55, false);
    internal static readonly Motion Natural = new(1.05, 1.00, true);
    internal static readonly Motion Lively = new(0.80, 1.40, true);

    internal Motion Normalize() => new(
        Math.Clamp(TurnInterval, 0.70, 3.00),
        Math.Clamp(Strength, 0.40, 1.60),
        Bell);
}

internal record Preferences
{
    public string ThemeId { get; init; } = ThemeLibrary.BuiltIn.Id;
    public bool GlobalKeyboard { get; init; }
    public bool ClickThrough { get; init; }
    public bool ReducedMotion { get; init; }
    public bool Muted { get; init; }
    public double Volume { get; init; } = 0.36;
    public Motion Motion { get; init; } = Motion.Natural;
    public double? Left { get; init; }
    public double? Top { get; init; }

    private static readonly string FilePath = Path.Combine(LocalData.Root, "settings.json");

    internal static Preferences Load()
    {
        try
        {
            if (!File.Exists(FilePath)) return new Preferences();
            var saved = JsonSerializer.Deserialize<Preferences>(LocalData.ReadFile(FilePath, 64 * 1024));
            return saved is null ? new Preferences() : saved with
            {
                Motion = (saved.Motion ?? Motion.Natural).Normalize(),
                Volume = Math.Clamp(saved.Volume, 0, 1)
            };
        }
        catch (Exception error) when (LocalData.IsFileError(error))
        {
            return new Preferences();
        }
    }

    internal void Save() => LocalData.WriteFile(FilePath, JsonSerializer.SerializeToUtf8Bytes(this));
}

internal static class LocalData
{
    internal static readonly string Root = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "XiyanDesktopPet");

    internal static bool IsFileError(Exception error) => error is IOException or UnauthorizedAccessException
        or JsonException or ArgumentException or NotSupportedException or FileFormatException or InvalidOperationException
        or System.Runtime.InteropServices.ExternalException;

    internal static byte[] ReadFile(string path, int limit)
    {
        var attrs = File.GetAttributes(path);
        if ((attrs & (FileAttributes.Directory | FileAttributes.ReparsePoint)) != 0)
            throw new IOException("请选用普通的本地文件。");

        using var stream = File.OpenRead(path);
        if (stream.Length == 0 || stream.Length > limit)
            throw new IOException("文件为空或超过大小限制。");
        var bytes = new byte[(int)stream.Length];
        stream.ReadExactly(bytes);
        return bytes;
    }

    internal static void WriteFile(string path, byte[] bytes)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var pending = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            File.WriteAllBytes(pending, bytes);
            File.Move(pending, path, overwrite: true);
        }
        finally
        {
            TryDelete(() => File.Delete(pending));
        }
    }

    internal static void TryDelete(Action action)
    {
        try { action(); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
    }
}

internal enum Pose { Idle, Front, Side, OverShoulder }

internal record ThemeChoice(string Id, string Name);
internal record ThemeAnchors(Point Key, Point Tail, Point Bell, Point Status)
{
    internal static readonly ThemeAnchors Default = new(new(318, 70), new(318, 102), new(123, 124), new(65, 15));
    internal static readonly ThemeAnchors KeyOnly = new(new(200, 80), new(200, 104), new(200, 117), new(200, 38));
}

internal record Theme(ThemeChoice Choice, ThemeAnchors Anchors, IReadOnlyList<BitmapSource> Frames);

internal sealed class ThemeLibrary
{
    internal static readonly ThemeChoice BuiltIn = new("builtin", "仅显示按键");
    private static readonly string[] PoseNames = ["idle", "front", "side", "overShoulder"];
    private static readonly Regex ThemeId = new(@"\A[a-z0-9][a-z0-9_-]{0,47}\z", RegexOptions.CultureInvariant);
    private static readonly JsonSerializerOptions Json = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase };
    private static readonly string Root = Path.Combine(LocalData.Root, "Themes");

    private record Coordinates(double? X, double? Y);
    private record Anchors(Coordinates? Key, Coordinates? Tail, Coordinates? Bell, Coordinates? Status);
    private record Manifest(int FormatVersion, string Id, string Name, Dictionary<string, string>? Poses, Anchors? Anchors);
    private record Pack(Theme Theme, byte[] Manifest, Dictionary<string, byte[]> Files);

    internal IReadOnlyList<ThemeChoice> Choices()
    {
        if (!Directory.Exists(Root)) return [BuiltIn];

        var choices = new List<ThemeChoice> { BuiltIn };
        foreach (var path in Directory.EnumerateDirectories(Root).Order(StringComparer.Ordinal))
        {
            var id = Path.GetFileName(path);
            if (!ValidId(id)) continue;
            try { choices.Add(ReadManifest(path, id).Choice); }
            catch (Exception error) when (LocalData.IsFileError(error)) { }
        }
        return choices;
    }

    internal Theme? Load(string id)
    {
        if (id == BuiltIn.Id) return null;
        if (!ValidId(id)) throw new IOException("主题 ID 无效。");
        return ReadPack(Path.Combine(Root, id), id).Theme;
    }

    internal Theme Import(string folder)
    {
        var pack = ReadPack(folder, null);
        Directory.CreateDirectory(Root);
        var nonce = Guid.NewGuid().ToString("N");
        var pending = Path.Combine(Root, ".import-" + nonce);
        var backup = Path.Combine(Root, ".backup-" + nonce);
        var destination = Path.Combine(Root, pack.Theme.Choice.Id);
        try
        {
            Directory.CreateDirectory(pending);
            File.WriteAllBytes(Path.Combine(pending, "theme.json"), pack.Manifest);
            foreach (var (file, contents) in pack.Files)
                File.WriteAllBytes(Path.Combine(pending, file), contents);

            if (Directory.Exists(destination))
                Directory.Move(destination, backup);
            try { Directory.Move(pending, destination); }
            catch
            {
                if (Directory.Exists(backup)) Directory.Move(backup, destination);
                throw;
            }
            LocalData.TryDelete(() => Directory.Delete(backup, recursive: true));
            return pack.Theme;
        }
        finally
        {
            LocalData.TryDelete(() => Directory.Delete(pending, recursive: true));
        }
    }

    private static (Manifest Manifest, ThemeChoice Choice, byte[] Bytes) ReadManifest(string folder, string? expectedId)
    {
        if ((File.GetAttributes(folder) & FileAttributes.ReparsePoint) != 0)
            throw new IOException("请选用实际存放主题文件的文件夹。");

        var bytes = LocalData.ReadFile(Path.Combine(folder, "theme.json"), 64 * 1024);
        var manifest = JsonSerializer.Deserialize<Manifest>(bytes, Json);
        var name = manifest?.Name?.Trim();
        if (manifest is null || manifest.FormatVersion != 1 || !ValidId(manifest.Id)
            || (expectedId is not null && manifest.Id != expectedId)
            || string.IsNullOrEmpty(name) || System.Globalization.StringInfo.ParseCombiningCharacters(name).Length > 48
            || manifest.Poses is null)
            throw new IOException("theme.json 的主题版本、ID、名称或姿态配置无效。");
        return (manifest, new(manifest.Id, name), bytes);
    }

    private static Pack ReadPack(string folder, string? expectedId)
    {
        var (manifest, choice, bytes) = ReadManifest(folder, expectedId);
        var files = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
        var decoded = new Dictionary<string, BitmapSource>(StringComparer.OrdinalIgnoreCase);
        var frames = new BitmapSource[PoseNames.Length];
        for (int index = 0; index < PoseNames.Length; index++)
        {
            var pose = PoseNames[index];
            if (!manifest.Poses!.TryGetValue(pose, out var file) || !ValidFilename(file))
                throw new IOException($"姿态 {pose} 需要指向主题文件夹内的一张 PNG。");

            if (!decoded.TryGetValue(file, out var frame))
            {
                var png = LocalData.ReadFile(Path.Combine(folder, file), 4 * 1024 * 1024);
                frame = DecodeSprite(png);
                decoded.Add(file, frame);
                files.Add(file, png);
            }
            frames[index] = frame;
        }

        var defaults = ThemeAnchors.Default;
        var anchors = new ThemeAnchors(
            ReadPoint(manifest.Anchors?.Key, defaults.Key),
            ReadPoint(manifest.Anchors?.Tail, defaults.Tail),
            ReadPoint(manifest.Anchors?.Bell, defaults.Bell),
            ReadPoint(manifest.Anchors?.Status, defaults.Status));
        return new(new(choice, anchors, frames), bytes, files);
    }

    private static BitmapSource DecodeSprite(byte[] png)
    {
        // Inspect dimensions before decoding, so a small compressed file cannot allocate a huge image.
        ReadOnlySpan<byte> data = png;
        if (data.Length < 33 || !data[..8].SequenceEqual(new byte[] { 137, 80, 78, 71, 13, 10, 26, 10 })
            || !data.Slice(12, 4).SequenceEqual("IHDR"u8))
            throw new IOException("主题素材须为 PNG。");

        var width = ReadInt(data[16..]);
        var height = ReadInt(data[20..]);
        if (width is <= 0 or > 1600 || height is <= 0 or > 688 || width * 172 != height * 400)
            throw new IOException("PNG 须为 400 × 172 比例，最大 1600 × 688。");

        for (var offset = 8; offset <= data.Length - 12;)
        {
            var length = ReadInt(data[offset..]);
            if (length < 0 || length > data.Length - offset - 12)
                throw new IOException("PNG 数据不完整。");
            if (data.Slice(offset + 4, 4).SequenceEqual("acTL"u8))
                throw new IOException("主题需要静态 PNG。");
            offset += length + 12;
        }

        using var stream = new MemoryStream(png, writable: false);
        var decoder = new PngBitmapDecoder(stream, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
        var frame = decoder.Frames[0];
        if (decoder.Frames.Count != 1 || frame.PixelWidth != width || frame.PixelHeight != height)
            throw new IOException("主题需要静态 PNG。");
        frame.Freeze();
        return frame;
    }

    private static int ReadInt(ReadOnlySpan<byte> bytes) =>
        System.Buffers.Binary.BinaryPrimitives.ReadInt32BigEndian(bytes);

    private static bool ValidId(string? id) =>
        id is not null && id != BuiltIn.Id && !ReservedDeviceName(id) && ThemeId.IsMatch(id);

    private static bool ValidFilename(string? file) =>
        !string.IsNullOrEmpty(file) && System.Text.Encoding.UTF8.GetByteCount(file) <= 120
        && !file.StartsWith('.') && file.IndexOfAny(Path.GetInvalidFileNameChars()) < 0
        && string.Equals(Path.GetExtension(file), ".png", StringComparison.OrdinalIgnoreCase)
        && !ReservedDeviceName(file.Split('.')[0].TrimEnd());

    private static bool ReservedDeviceName(string name)
    {
        var item = name.ToUpperInvariant();
        return item is "CON" or "PRN" or "AUX" or "NUL"
            || (item.Length == 4 && "123456789¹²³".Contains(item[3])
                && (item.StartsWith("COM", StringComparison.Ordinal) || item.StartsWith("LPT", StringComparison.Ordinal)));
    }

    private static Point ReadPoint(Coordinates? coordinates, Point fallback)
    {
        if (coordinates is null) return fallback;
        if (coordinates.X is >= 0 and < 400 && coordinates.Y is >= 0 and < 172)
            return new Point(coordinates.X.Value, coordinates.Y.Value);
        throw new IOException("挂点坐标须在 400 × 172 画布内。");
    }
}

internal enum Sound { Bounce, Touch, Finished, Attention }

internal sealed class Audio : IDisposable
{
    private readonly MediaPlayer player = new();
    private readonly Dictionary<Sound, string> clips = new();
    private string? openedPath;
    private static readonly string Root = Path.Combine(LocalData.Root, "Sounds");
    private static readonly string[] Extensions = [".wav", ".mp3", ".m4a"];

    internal Audio()
    {
        foreach (var sound in Enum.GetValues<Sound>())
        {
            var path = Extensions.Select(ext => Path.Combine(Root, sound + ext)).FirstOrDefault(File.Exists);
            if (path is not null) clips[sound] = path;
        }
    }

    internal bool Has(Sound sound) => clips.ContainsKey(sound);

    internal async Task ImportAsync(Sound sound, string file)
    {
        var extension = Path.GetExtension(file).ToLowerInvariant();
        if (!Extensions.Contains(extension))
            throw new IOException("请选择 WAV、MP3 或 M4A 音频。");

        var data = LocalData.ReadFile(file, 20 * 1024 * 1024);
        var path = Path.Combine(Root, sound + extension);
        Directory.CreateDirectory(Root);
        var pending = Path.Combine(Root, Guid.NewGuid().ToString("N") + extension);
        try
        {
            File.WriteAllBytes(pending, data);
            await ValidateAsync(pending);
            player.Close();
            openedPath = null;
            File.Move(pending, path, overwrite: true);
            foreach (var other in Extensions.Where(ext => ext != extension))
                LocalData.TryDelete(() => File.Delete(Path.Combine(Root, sound + other)));
            clips[sound] = path;
        }
        finally
        {
            LocalData.TryDelete(() => File.Delete(pending));
        }
    }

    private static async Task ValidateAsync(string path)
    {
        var probe = new MediaPlayer();
        var decoded = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        probe.MediaOpened += (_, _) => decoded.TrySetResult(probe.NaturalDuration.HasTimeSpan);
        probe.MediaFailed += (_, _) => decoded.TrySetResult(false);
        try
        {
            probe.Open(new Uri(path));
            if (!await decoded.Task.WaitAsync(TimeSpan.FromSeconds(5)))
                throw new IOException("Windows 无法解码此音频。");
        }
        catch (TimeoutException)
        {
            throw new IOException("读取音频超时。");
        }
        finally { probe.Close(); }
    }

    internal void Play(Sound sound, double volume)
    {
        if (volume <= 0 || !clips.TryGetValue(sound, out var path)) return;
        if (openedPath != path)
        {
            player.Open(new Uri(path));
            openedPath = path;
        }
        player.Volume = volume;
        player.Position = TimeSpan.Zero;
        player.Play();
    }

    internal void Stop() => player.Stop();

    public void Dispose() => player.Close();
}
