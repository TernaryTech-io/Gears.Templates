// Only ModelLibrary from the models: importing their namespace would let a model's name (Task, say) clash with a framework type.
using ModelLibrary = GearsApp.Models.ModelLibrary;
using Gears.Data;
using Gears.Data.GearsProvider;
using Gears.Connectors;
using Gears.Pipelines.Data;
using Gears.Search;
using Gears.Vault;

namespace GearsApp.Worker;

/// <summary>
/// The vault's record interface in the Worker: the environment's secrets and credentials, set on
/// the Studio's Vault page, in the project database's <c>gears_vault</c> table (the app reads the
/// same table). Gears.Data finds an interface's data source only in its own assembly, so the
/// record, and its data source in <c>GearsVault.Data.cs</c>, live here.
/// </summary>
/// <remarks>Gears owns this file: it's brought up to the current template when the model is saved.</remarks>
public interface IGearsVaultRecord : IRecord;

/// <summary>A secret, as Gears stores it: the value encrypted.</summary>
[DbTable("gears_vault")]
public class GearsVaultSecret : RecordBase, IGearsVaultRecord
{
    public string Name { get; set; } = string.Empty;
    public string? Description { get; set; }
    public string? ProtectedValue { get; set; }
    public DateTime? UpdatedAt { get; set; }
    public string? UpdatedBy { get; set; }
}

/// <summary>A record's change waiting for the search pipeline (Search-Plan SR3), beside the vault: Gears makes the table.</summary>
[DbTable(SearchChangeRecord.TableName)]
public class GearsSearchChange : SearchChangeRecord, IGearsVaultRecord;

/// <summary>A search index's state (Search-Plan SR3), beside the vault: its alias's index, one being rebuilt, the files' cursor.</summary>
[DbTable(SearchStateRecord.TableName)]
public class GearsSearchState : SearchStateRecord, IGearsVaultRecord;

/// <summary>Registers the environment's vault for node types: its secrets (<see cref="IGearsSecrets"/>), credentials (<see cref="IConnectorCredentials"/>) and the search change queue (<see cref="ISearchQueue"/>).</summary>
public static class GearsVault
{
    /// <summary>
    /// The vault on the project database, decrypted with the environment's key, which Gears gives
    /// the Worker when it starts it (<c>Gears:VaultKey</c>).
    /// </summary>
    public static IServiceCollection AddGearsVault(this IServiceCollection services, IConfiguration configuration)
    {
        var settings = DependenctInjectionExtentions.ReadSettings(configuration, ModelLibrary.DatabaseName);
        settings.Protection.NeverDeleteDatabase = true;
        // Gears makes the table; the project's migrations never touch it.
        settings.Migrations.Enabled = false;
        services.UseGearsProviderDataSource(typeof(IGearsVaultRecord), settings);
        services.AddSingleton<IGearsSecrets>(sp => new StoredSecrets(
            () => [.. sp.GetRequiredService<GearsVaultProvider>().Find<GearsVaultSecret>(q => q.ToList()).Select(s => new StoredSecret(s.Name, s.ProtectedValue))],
            configuration[StoredSecrets.KeySetting]));
        services.AddSingleton<IConnectorCredentials>(sp => new VaultCredentials(sp.GetRequiredService<IGearsSecrets>()));
        // The search change queue and the indexes' state, for the search pipeline's nodes (Search-Plan SR3).
        services.AddSingleton<ISearchQueue>(sp => new ProviderSearchQueue<IGearsVaultRecord, GearsSearchChange, GearsSearchState>(sp.GetRequiredService<GearsVaultProvider>()));
        return services;
    }
}
