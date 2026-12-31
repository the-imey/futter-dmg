namespace FUtter;

public sealed record DownloadSource(string Name, string Url, string Sha256);

public static class DownloadSources
{
    /// GitHub raw serves the original gzip bytes, whose checksum differs from
    /// the Hugging Face catalog copy. Let gzip CRC validation cover GitHub and
    /// use the catalog hash for Hugging Face.
    public static IReadOnlyList<DownloadSource> Candidates(
        string? githubBase,
        string? huggingfaceBase,
        string file,
        string catalogSha256)
    {
        var result = new List<DownloadSource>();
        if (!string.IsNullOrWhiteSpace(githubBase))
        {
            result.Add(new DownloadSource("GitHub", githubBase + file, ""));
        }
        if (!string.IsNullOrWhiteSpace(huggingfaceBase))
        {
            result.Add(new DownloadSource("Hugging Face", huggingfaceBase + file, catalogSha256));
        }
        return result;
    }
}
