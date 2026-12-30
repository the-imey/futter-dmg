using System.Text.Json;
using System.Text.Json.Serialization;

namespace FUtter;

public sealed class Catalog
{
    [JsonPropertyName("schema")] public int Schema { get; set; }
    [JsonPropertyName("tinyasr_commit")] public string TinyAsrCommit { get; set; } = "";
    [JsonPropertyName("model_revision")] public string ModelRevision { get; set; } = "";
    [JsonPropertyName("github_base")] public string GithubBase { get; set; } = "";
    [JsonPropertyName("huggingface_base")] public string HuggingFaceBase { get; set; } = "";
    [JsonPropertyName("assets")] public List<CatalogAsset> Assets { get; set; } = new();
    [JsonPropertyName("packs")] public List<ModelPack> Packs { get; set; } = new();
    [JsonPropertyName("languages")] public List<CatalogLanguage> Languages { get; set; } = new();

    public static Catalog? Bundled()
    {
        try
        {
            var json = FutterCore.CatalogJson();
            return JsonSerializer.Deserialize<Catalog>(json);
        }
        catch (Exception ex)
        {
            System.Diagnostics.Debug.WriteLine($"FUtter catalog: {ex}");
            return null;
        }
    }

    public CatalogLanguage? Language(string code) =>
        Languages.FirstOrDefault(l => string.Equals(l.Code, code, StringComparison.OrdinalIgnoreCase));

    public ModelPack? Pack(string id) => Packs.FirstOrDefault(p => p.Id == id);

    public CatalogAsset? Asset(string id) => Assets.FirstOrDefault(a => a.Id == id);

    public IEnumerable<CatalogLanguage> PrimaryLanguages => Languages.Where(l => l.Primary);

    public List<CatalogLanguage> SortedLanguages()
    {
        var primary = Languages.Where(l => l.Primary).ToList();
        var rest = Languages.Where(l => !l.Primary).OrderBy(l => l.Name, StringComparer.OrdinalIgnoreCase);
        return primary.Concat(rest).ToList();
    }
}

public sealed class CatalogAsset
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("file")] public string File { get; set; } = "";
    [JsonPropertyName("output")] public string Output { get; set; } = "";
    [JsonPropertyName("size")] public long Size { get; set; }
    [JsonPropertyName("sha256")] public string Sha256 { get; set; } = "";
}

public sealed class ModelPack
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("file")] public string File { get; set; } = "";
    [JsonPropertyName("size")] public long Size { get; set; }
    [JsonPropertyName("sha256")] public string Sha256 { get; set; } = "";
    [JsonPropertyName("languages")] public List<string> Languages { get; set; } = new();
}

public sealed class CatalogLanguage
{
    [JsonPropertyName("code")] public string Code { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("nativeName")] public string NativeName { get; set; } = "";
    [JsonPropertyName("pack")] public string Pack { get; set; } = "";
    [JsonPropertyName("primary")] public bool Primary { get; set; }

    public string Id => Code;
}

public static class SizeFormatting
{
    public static string FileSize(this long bytes)
    {
        double mb = bytes / (1024.0 * 1024.0);
        return mb >= 10 ? $"{mb:0} MB" : $"{mb:0.0} MB";
    }
}
