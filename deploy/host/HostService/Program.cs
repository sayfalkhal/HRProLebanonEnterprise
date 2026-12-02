using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

if (args.Length != 2 || (args[0] != "--settings" && args[0] != "--check"))
{
    Console.Error.WriteLine("Specify --settings <absolute JSON path> or --check <absolute JSON path>.");
    return 2;
}

try
{
    var settings = HostSettings.Load(args[1]);
    if (args[0] == "--check")
    {
        Console.WriteLine($"Settings valid for {settings.PublicHost}:{settings.HttpsPort}.");
        return 0;
    }

    var builder = Host.CreateApplicationBuilder(Array.Empty<string>());
    builder.Services.AddWindowsService(options => options.ServiceName = "HRProLebanon.Api");
    builder.Services.AddSingleton(settings);
    builder.Services.AddHostedService<ApiWorker>();
    builder.Logging.AddEventLog(options => options.SourceName = "HRProLebanon.Api");
    using var app = builder.Build();
    await app.RunAsync();
    return 0;
}
catch (Exception error)
{
    Console.Error.WriteLine($"Host service could not start: {error.GetType().Name}.");
    return 1;
}
