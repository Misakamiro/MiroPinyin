using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Text.Json.Nodes;
using YamlDotNet.RepresentationModel;

namespace Miro;

public sealed partial class Manager {
    internal const string Lexicon = "miro_lex.idx";
    const int Buckets = 26 * 26 * 26;

    internal void ConfigureCollection(JsonObject patch,bool smart,string? source=null) {
        const string mine="lua_translator@*miro_gc";
        const string prefix="engine/translators/@";
        foreach(var entry in patch.Where(x=>x.Key.StartsWith(prefix)&&x.Value?.ToString()==mine).ToArray())
            patch.Remove(entry.Key);
        if(!smart||patch.ContainsKey("engine")||patch.ContainsKey("engine/translators")||
           patch.Any(x=>x.Key.StartsWith(prefix)||x.Key.StartsWith("engine/translators/+")&&x.Key!="engine/translators/+"))return;
        // Only replace the stock GC translator in a known position. No changes
        // to the upstream schema or to a user's own force_gc.lua.
        var yaml=new YamlStream();
        try{
            using var reader=File.OpenText(source??Safe("rime_ice.schema.yaml"));
            yaml.Load(reader);
            if(yaml.Documents.Count!=1||yaml.Documents[0].RootNode is not YamlMappingNode root||
               !root.Children.TryGetValue("engine",out var engine)||engine is not YamlMappingNode map||
               !map.Children.TryGetValue("translators",out var nodes)||nodes is not YamlSequenceNode names)return;
            for(int idx=0;idx<names.Children.Count;idx++){
                if(names.Children[idx] is YamlScalarNode {Value:"lua_translator@*force_gc"}){
                    patch[prefix+idx]=mine;
                    return;
                }
            }
        }catch(YamlDotNet.Core.YamlException){return;}
    }

    // The Lua reader seeks into a frequency-ordered bucket. The two directions
    // let a typo at either end of a word leave at least one usable lookup key.
    static int Bucket(string key, bool suffix) {
        var id = 0;
        for(int i=0;i<3;i++) {
            int n=suffix?key.Length-1-i:i;
            id=id*26+(n<0||n>=key.Length?0:key[n]-'a');
        }
        return id+(suffix?Buckets:0);
    }

    internal void BuildLexicon() {
        var dict=Safe("rime_ice.dict.yaml");
        if(!File.Exists(dict))throw new InvalidDataException("缺少主词典。");
        var groups=new List<(int Weight,string Row)>?[Buckets*2];
        int pairs=0;
        var inputs=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach(var line in File.ReadLines(dict)) {
            var m=Regex.Match(line,@"^\s*-\s*['""]?(cn_dicts/[a-zA-Z0-9_-]+)['""]?\s*(?:#.*)?$");
            if(!m.Success||!inputs.Add(m.Groups[1].Value))continue;
            var file=Safe(m.Groups[1].Value+".dict.yaml");
            if(!File.Exists(file))continue;
            bool personal=m.Groups[1].Value.StartsWith("cn_dicts/personal_")||m.Groups[1].Value=="cn_dicts/miro_microsoft";
            bool baseTable=m.Groups[1].Value=="cn_dicts/base";
            foreach(var row in File.ReadLines(file,Encoding.UTF8)) {
                if(row.Length<3||row[0]=='#')continue;
                var fields=row.Split('\t',4);
                if(fields.Length<2||fields[0].Length is <1 or >8||fields[0].Any(c=>c<'\u3400'||c>'\u9fff'))continue;
                var code=fields[1].Trim();
                if(code.Length is 0 or >48||code.Any(c=>c!=' '&&c is <'a' or >'z')||
                   code.Count(c=>c==' ')+1!=fields[0].Length||code.Contains("  "))continue;
                var key=code.Replace(" ","");
                int weight=fields.Length>=3&&int.TryParse(fields[2],out var f)?Math.Clamp(f,1,10000000):1;
                if(baseTable&&fields[0].Length==2)pairs++;
                if(fields[0].Length>2&&weight<50&&!personal&&!m.Groups[1].Value.Contains("/miro_"))continue;
                string entry=$"{key}:{fields[0]}:{weight}:{code}\n";
                (groups[Bucket(key,false)]??=[]).Add((weight,entry));
                if(key.Length>=4)(groups[Bucket(key,true)]??=[]).Add((weight,entry));
            }
            Cancel.ThrowIfCancellationRequested();
        }
        if(pairs==0&&inputs.Contains("cn_dicts/base"))throw new InvalidDataException("双字索引为空，已保留旧词库。");
        string dest=Safe(Lexicon),tmp=dest+"."+Guid.NewGuid().ToString("N");
        try {
            using(var output=new BinaryWriter(new FileStream(tmp,FileMode.CreateNew,FileAccess.Write,FileShare.None))) {
                output.Write("MLEX15\n"u8);
                var offsets=new int[groups.Length+1];
                output.BaseStream.Position+=4*offsets.Length;
                for(int i=0;i<groups.Length;i++) {
                    offsets[i]=checked((int)output.BaseStream.Position);
                    if(groups[i] is not {} group)continue;
                    foreach(var entry in group.OrderByDescending(e=>e.Weight).Distinct())
                        output.Write(Encoding.UTF8.GetBytes(entry.Row));
                    groups[i]=null;
                }
                offsets[^1]=checked((int)output.BaseStream.Position);
                output.BaseStream.Position=7;
                foreach(var pos in offsets)output.Write(pos);
                output.Flush();
            }
            using(var check=new BinaryReader(File.OpenRead(tmp))) {
                if(!check.ReadBytes(7).AsSpan().SequenceEqual("MLEX15\n"u8))throw new InvalidDataException("索引头无效");
                int last=0;
                for(int i=0;i<=groups.Length;i++) {
                    var n=check.ReadInt32();
                    if(n<last||n>check.BaseStream.Length)throw new InvalidDataException("索引损坏");
                    last=n;
                }
                if(last!=check.BaseStream.Length)throw new InvalidDataException("索引不完整");
            }
            File.Move(tmp,dest,true);
        }finally{File.Delete(tmp);}
    }
}
