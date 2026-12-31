using System.Buffers.Binary;
using System.Text;

namespace FUtter;

public static class FontHelper
{
    public static string ReadFamilyName(string path)
    {
        try
        {
            using var stream = File.OpenRead(path);
            using var reader = new BinaryReader(stream);
            stream.Position = 4;
            int numTables = BinaryPrimitives.ReadUInt16BigEndian(reader.ReadBytes(2));
            stream.Position = 12;
            int nameOffset = -1;
            for (int i = 0; i < numTables; i++)
            {
                byte[] tag = reader.ReadBytes(4);
                stream.Position += 4;
                uint offset = BinaryPrimitives.ReadUInt32BigEndian(reader.ReadBytes(4));
                uint length = BinaryPrimitives.ReadUInt32BigEndian(reader.ReadBytes(4));
                if (Encoding.ASCII.GetString(tag) == "name")
                {
                    nameOffset = checked((int)offset);
                    break;
                }
            }
            if (nameOffset < 0) return "";
            stream.Position = nameOffset;
            stream.Position += 2; // format
            int count = BinaryPrimitives.ReadUInt16BigEndian(reader.ReadBytes(2));
            int stringOffset = BinaryPrimitives.ReadUInt16BigEndian(reader.ReadBytes(2));
            long stringsBase = nameOffset + stringOffset;
            string? preferredTypographic = null;
            string? preferredLegacy = null;
            string? anyTypographic = null;
            string? anyLegacy = null;
            string? fallback = null;
            for (int i = 0; i < count; i++)
            {
                int platform = BinaryPrimitives.ReadUInt16BigEndian(reader.ReadBytes(2));
                stream.Position += 2; // encoding
                int language = BinaryPrimitives.ReadUInt16BigEndian(reader.ReadBytes(2));
                int nameId = BinaryPrimitives.ReadUInt16BigEndian(reader.ReadBytes(2));
                int length = BinaryPrimitives.ReadUInt16BigEndian(reader.ReadBytes(2));
                int offset = BinaryPrimitives.ReadUInt16BigEndian(reader.ReadBytes(2));
                if (nameId != 1 && nameId != 16) continue;
                long end = stream.Position;
                stream.Position = stringsBase + offset;
                byte[] data = reader.ReadBytes(length);
                stream.Position = end;
                string? value = platform == 3 ? Encoding.BigEndianUnicode.GetString(data) : Encoding.ASCII.GetString(data);
                if (string.IsNullOrWhiteSpace(value)) continue;
                if (platform == 3 && language == 0x0409)
                {
                    if (nameId == 16) preferredTypographic ??= value;
                    else preferredLegacy ??= value;
                }
                else if (platform == 3)
                {
                    if (nameId == 16) anyTypographic ??= value;
                    else anyLegacy ??= value;
                }
                else
                {
                    fallback ??= value;
                }
            }
            // DirectWrite and WinUI resolve the typographic family (name ID 16)
            // first; fall back to the legacy family (name ID 1) when absent.
            return preferredTypographic ?? anyTypographic ?? preferredLegacy ?? anyLegacy ?? fallback ?? "";
        }
        catch
        {
            return "";
        }
    }
}
