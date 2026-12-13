using System.Security.Cryptography.X509Certificates;
using System.Text.Json;
using System.Text.Json.Serialization;

public sealed record HostSettings
{
    public required string PublicHost { get; init; }
    public required string BindAddress { get; init; }
    public required int HttpsPort { get; init; }
    public required int DatabasePort { get; init; }
    public required string ApiProgram { get; init; }
    public required string TlsCertificate { get; init; }
    public required string TlsPrivateKey { get; init; }
    public required string DatabasePasswordFile { get; init; }
    public required string FieldEncryptionKeyFile { get; init; }

    public static HostSettings Load(string path)
    {
        if (!Path.IsPathFullyQualified(path))
            throw new InvalidDataException("An absolute settings path is required.");
        using var input = File.OpenRead(path);
        if (input.Length is <= 0 or > 16384)
            throw new InvalidDataException("Invalid settings file size.");
        var settings = JsonSerializer.Deserialize<HostSettings>(
            input,
            new JsonSerializerOptions { UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow }
        ) ?? throw new InvalidDataException("Settings are empty.");
        if (Uri.CheckHostName(settings.PublicHost) is not (UriHostNameType.Dns or UriHostNameType.IPv4)
            || !System.Net.IPAddress.TryParse(settings.BindAddress, out _)
            || settings.HttpsPort is < 1024 or > 65535
            || settings.DatabasePort is < 1024 or > 65535
            || settings.HttpsPort == settings.DatabasePort)
            throw new InvalidDataException("Invalid host connection settings.");

        foreach (var file in new[] { settings.ApiProgram, settings.TlsCertificate, settings.TlsPrivateKey, settings.DatabasePasswordFile, settings.FieldEncryptionKeyFile })
        {
            if (!Path.IsPathFullyQualified(file) || !File.Exists(file))
                throw new InvalidDataException("A required host file is unavailable.");
        }
        using var certificate = X509Certificate2.CreateFromPemFile(settings.TlsCertificate, settings.TlsPrivateKey);
        var now = DateTime.UtcNow;
        if (!certificate.HasPrivateKey
            || now < certificate.NotBefore.ToUniversalTime()
            || now >= certificate.NotAfter.ToUniversalTime()
            || !certificate.MatchesHostname(settings.PublicHost, allowWildcards: false, allowCommonName: false))
            throw new InvalidDataException("The HTTPS certificate does not match the selected host or is not currently valid.");
        return settings;
    }
}
