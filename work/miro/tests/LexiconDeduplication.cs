using System.IO;
using System.Text;

namespace Miro;

public sealed partial class Manager {
    internal static void VerifyLexiconDeduplication(){
        (string Primary,string Short) Build(bool personalFirst){
            var m=new Manager(Directory.CreateTempSubdirectory("Miro-Test-index-dedup-").FullName);
            var names=personalFirst?new[]{"personal_demo","base"}:new[]{"base","personal_demo"};
            Put(m.Safe("rime_ice.dict.yaml"),"import_tables:\n"+string.Join("\n",names.Select(n=>"  - cn_dicts/"+n))+"\n...\n");
            Put(m.Safe("cn_dicts/base.dict.yaml"),
                "你好\tni hao\t100\n拟好\tni hao\t90\n西安\txi an\t100\n交通安全\tjiao tong an quan\t4000\n交通安排\tjiao tong an pai\t200\n");
            Put(m.Safe("cn_dicts/personal_demo.dict.yaml"),
                "你好\tni hao\t100\n你好\tni hao\t200000\n你好\tni hao\t150000\n你号\tni hao\t500000\n西安\tx ian\t200\n交通安全\tjiao tong an quan\t800000\n交通安排\tjiao tong an pai\t90000\n");
            m.BuildLexicon();
            using var input=new BinaryReader(File.OpenRead(m.Safe(Lexicon)));
            if(!input.ReadBytes(7).AsSpan().SequenceEqual("MLEX15\n"u8))throw new Exception("Wrong index header");
            var offsets=Enumerable.Range(0,2*Buckets+1).Select(_=>input.ReadInt32()).ToArray();
            var primary=Encoding.UTF8.GetString(input.ReadBytes(offsets[^1]-offsets[0]));
            if(!input.ReadBytes(6).AsSpan().SequenceEqual("SLEX1\n"u8))throw new Exception("Missing short index");
            int bytes=input.ReadInt32();input.ReadBytes(16);
            const int shortHeader=(1<<23)/4+(1<<23)/16+4*((1<<16)+1);
            input.ReadBytes(shortHeader);
            return(primary,Encoding.UTF8.GetString(input.ReadBytes(bytes-shortHeader)));
        }
        var first=Build(true);var second=Build(false);
        if(first!=second)throw new Exception("Dictionary order changed the deduplicated text");
        var primary=first.Primary.Split('\n');
        var words=first.Short.Split('\n');
        if(primary.Count(x=>x=="nihao:你好:200000:ni hao")!=2||
           primary.Any(x=>x.StartsWith("nihao:你好:")&&x!="nihao:你好:200000:ni hao"))
            throw new Exception("Duplicate primary reading remained");
        if(!primary.Contains("xian:西安:200:x ian")||!primary.Contains("xian:西安:100:xi an"))
            throw new Exception("Alternate syllable boundary lost");
        var shortCandidates=words.Where(x=>x.StartsWith("nihao:",StringComparison.Ordinal)).ToArray();
        if(!shortCandidates.SequenceEqual(new[]{"nihao:你号:500000:","nihao:你好:200000:100","nihao:拟好:90"}))
            throw new Exception("Short duplicate, order or public weight incorrect");
        if(words.Count(x=>x.StartsWith("xian:西安:",StringComparison.Ordinal))!=1||!words.Contains("xian:西安:200:100")||
           !words.Contains("jiaotonganquan:交通安全:4000")||
           words.Any(x=>x.StartsWith("jiaotonganpai:交通安排:",StringComparison.Ordinal)))
            throw new Exception("Long compound or alternate reading mixed private/public evidence");
        File.AppendAllText("check.log","PASS deterministic unique primary/short entries and independent public evidence\n");
    }
}
