using System.Diagnostics;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

public sealed class ApiWorker(HostSettings settings, ILogger<ApiWorker> log) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken cancellationToken)
    {
        var retrySeconds = 3;
        while (!cancellationToken.IsCancellationRequested)
        {
            var started = Stopwatch.StartNew();
            try
            {
                await RunApi(cancellationToken);
            }
            catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
            {
                return;
            }
            catch (Exception error)
            {
                log.LogError("The HR Pro API could not start or stopped unexpectedly: {ErrorType}", error.GetType().Name);
            }

            if (started.Elapsed > TimeSpan.FromMinutes(2))
                retrySeconds = 3;
            await Task.Delay(TimeSpan.FromSeconds(retrySeconds), cancellationToken);
            retrySeconds = Math.Min(retrySeconds * 2, 60);
        }
    }

    private async Task RunApi(CancellationToken token)
    {
        var password = (await File.ReadAllTextAsync(settings.DatabasePasswordFile, token)).TrimEnd('\r', '\n');
        if (string.IsNullOrEmpty(password) || password.Length > 256)
            throw new InvalidDataException("Invalid API database credential file.");
        var fieldKey = (await File.ReadAllTextAsync(settings.FieldEncryptionKeyFile, token)).Trim();
        try
        {
            if (Convert.FromBase64String(fieldKey).Length != 32)
                throw new InvalidDataException("Invalid private-field encryption key file.");
        }
        catch (FormatException)
        {
            throw new InvalidDataException("Invalid private-field encryption key file.");
        }
        var start = new ProcessStartInfo(settings.ApiProgram)
        {
            WorkingDirectory = Path.GetDirectoryName(settings.ApiProgram)!,
            UseShellExecute = false,
            CreateNoWindow = true,
        };
        start.Environment["HRPRO_MODE"] = "production";
        start.Environment["HRPRO_BIND"] = settings.BindAddress;
        start.Environment["HRPRO_PORT"] = settings.HttpsPort.ToString(System.Globalization.CultureInfo.InvariantCulture);
        start.Environment["HRPRO_DB_HOST"] = "127.0.0.1";
        start.Environment["HRPRO_DB_PORT"] = settings.DatabasePort.ToString(System.Globalization.CultureInfo.InvariantCulture);
        start.Environment["HRPRO_DB_NAME"] = "hrpro";
        start.Environment["HRPRO_DB_USER"] = "hrpro_api";
        start.Environment["HRPRO_DB_PASSWORD"] = password;
        start.Environment["HRPRO_FIELD_ENCRYPTION_KEY"] = fieldKey;
        start.Environment["HRPRO_TLS_CERT"] = settings.TlsCertificate;
        start.Environment["HRPRO_TLS_KEY"] = settings.TlsPrivateKey;

        using var process = Process.Start(start) ?? throw new InvalidOperationException("Could not start the HR Pro API.");
        try
        {
            await process.WaitForExitAsync(token);
            log.LogWarning("The HR Pro API exited with code {ExitCode}", process.ExitCode);
        }
        finally
        {
            if (!process.HasExited)
            {
                process.Kill(entireProcessTree: true);
                await process.WaitForExitAsync();
            }
        }
    }
}
