using System.IO;
using System.Text;

namespace Miro;

// Optional trailer after the original dictionary and inferred readings.
// Separate bit sets for prefixes, exact spellings and continuations.
// A positive bit only permits a lookup. The reader verifies the full row.
internal sealed class SpellingTable {
    const int Bits=1<<23, Slots=1<<16;
    const int FilterBytes=Bits/4+Bits/16, HeaderSize=FilterBytes+4*(Slots+1);
    const int Limit=24<<20;
    readonly byte[] bits=new byte[FilterBytes];
    readonly MemoryStream?[] blocks=new MemoryStream[Slots];
    readonly List<(byte[] Row,int Length,int Hash)> compounds=new();
    int bytes=HeaderSize;

    static int Hash(ReadOnlySpan<byte> text,int value=0) {
        foreach(byte b in text)value=(value*131+b)&(Bits-1);
        return value;
    }
    void Mark(int key)=>bits[key>>3]|=(byte)(1<<(key&7));

    void Continuation(int value)=>Mark(Bits*2+(value&(Bits/2-1)));

    public void AddExtension(string key,int tail=0) {
        // Keys here are at most 36 ASCII letters. Reuse the prefix hash
        // for the length check instead of allocating two more strings.
        Span<byte> bytes=stackalloc byte[key.Length];
        Encoding.ASCII.GetBytes(key,bytes);
        int prefix=Hash(bytes[..^tail]);
        Continuation(prefix);
        if(tail!=0)Continuation(prefix*131+'0'+tail);
    }

    public void Add(byte[] row,int weight,bool shared) {
        if(bytes>Limit)return;
        int end=Array.IndexOf(row,(byte)':');
        int hash=0;
        for(int i=0;i<end;i++){
            hash=(hash*131+row[i])&(Bits-1);
            if(i>=3)Mark(hash);
        }
        // The recall filter needs both the confirmed Han and the next
        // complete syllable. A matching pinyin prefix alone is too common.
        int length=Array.LastIndexOf(row,(byte)':');
        int syllable=length+1;
        int left=0;
        for(int i=syllable;i<row.Length&&left<=12;i++){
            if(row[i]!=' '&&row[i]!='\n')continue;
            if(left>0&&weight>=(left==3?3000:100))
                Continuation(Hash(row.AsSpan(syllable,i-syllable),Hash(row.AsSpan(end+1,left))));
            left+=3;
            syllable=i+1;
        }
        if(end>12){
            // Longer keys only corroborate a confirmed left word plus a repair.
            if(shared&&end<=24&&weight>=3000)compounds.Add((row,length,hash));
            return;
        }
        // A trailing colon marks a local-only row. It still participates in
        // direct word lookup, but cannot validate a generated combination.
        Store(row,shared?length:length+1,hash);
    }

    void Store(byte[] row,int length,int hash){
        bits[Bits/8+(hash>>3)]|=(byte)(1<<(hash&7));
        var block=blocks[hash&(Slots-1)]??=new MemoryStream();
        block.Write(row,0,length);
        block.WriteByte((byte)'\n');
        bytes+=length+1;
    }

    public void Write(BinaryWriter output) {
        // An exceptionally large custom dictionary still has its full
        // primary index. Never publish a partial negative filter.
        if(bytes>Limit||bytes==HeaderSize)return;
        // Reserve the existing table first, even for large imported dictionaries.
        foreach(var item in compounds){
            if(bytes+item.Length+1>Limit)break;
            Store(item.Row,item.Length,item.Hash);
        }
        output.Write("SLEX1\n"u8);
        output.Write(bytes);
        // Distinguish equal-sized rebuilds, including changes to enabled words.
        output.Write(Guid.NewGuid().ToByteArray());
        output.Write(bits);
        int position=HeaderSize;
        foreach(var block in blocks){
            output.Write(position);
            position+=(int)(block?.Length??0);
        }
        output.Write(position);
        foreach(var block in blocks){
            if(block!=null)output.Write(block.GetBuffer(),0,(int)block.Length);
        }
    }

    public static void Verify(BinaryReader input) {
        if(!input.ReadBytes(6).AsSpan().SequenceEqual("SLEX1\n"u8))throw new InvalidDataException("短词索引头无效");
        int length=input.ReadInt32();
        if(input.ReadBytes(16).Length!=16||length<=HeaderSize||length>Limit||input.BaseStream.Length-input.BaseStream.Position!=length)
            throw new InvalidDataException("短词索引长度异常");
        input.BaseStream.Position+=FilterBytes;
        int last=HeaderSize;
        for(int i=0;i<=Slots;i++){
            int offset=input.ReadInt32();
            if(offset<last||offset>length||i==0&&offset!=HeaderSize)throw new InvalidDataException("短词索引损坏");
            last=offset;
        }
        if(last!=length)throw new InvalidDataException("短词索引不完整");
    }
}
