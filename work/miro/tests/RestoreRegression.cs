using System.IO;
using System.IO.Compression;
using System.Text.Json;

namespace Miro;

public sealed partial class Manager {
    internal static void TestRestoreRegression(){
        var dir=Directory.CreateTempSubdirectory("Miro-Restore-Test-");
        try{
            Manager Fresh(string name){
                var m=new Manager(Path.Combine(dir.FullName,name));
                Directory.CreateDirectory(m.Root);
                Directory.CreateDirectory(m.Home);
                Put(m.State,JsonSerializer.Serialize(new Options{Smart=false,Days=0},Json));
                return m;
            }
            string Archive(Manager m,string name,params (string name,string? text)[] entries){
                Directory.CreateDirectory(m.Backups);
                var path=Path.Combine(m.Backups,name+".zip");
                using var zip=ZipFile.Open(path,ZipArchiveMode.Create);
                foreach(var (file,text) in entries){
                    var entry=zip.CreateEntry(file);
                    if(text!=null){using var writer=new StreamWriter(entry.Open());writer.Write(text);}
                }
                return path;
            }
            void Reject(Action action){
                try{action();}catch(IOException){return;}catch(InvalidDataException){return;}catch(NullReferenceException){return;}
                throw new Exception("Invalid restore was unexpectedly accepted.");
            }
            var m=Fresh("favorites");
            var empty=m.Backup();
            const string phrase="fixture\tfixture\t10\n";
            File.WriteAllText(m.Words,phrase);
            Thread.Sleep(25);
            m.Restore(empty);
            if(File.Exists(m.Words))throw new Exception("Known-absent favorites were not removed.");
            var legacy=Archive(m,"legacy",("weasel.custom.yaml","patch: {}"));
            File.WriteAllText(m.Words,phrase);
            Thread.Sleep(25);
            m.Restore(legacy);
            if(File.ReadAllText(m.Words)!=phrase)throw new Exception("Ambiguous legacy omission deleted favorites.");
            var conflict=Archive(m,"contradictory",("miro_words.tsv","replacement"),(WordsAbsentMarker,null));
            Thread.Sleep(25);
            Reject(()=>m.Restore(conflict));
            if(File.ReadAllText(m.Words)!=phrase)throw new Exception("Contradictory metadata changed favorites.");

            var skipped=Fresh("skipped-favorites");
            Directory.CreateDirectory(skipped.Words);
            var skippedBackup=skipped.Backup();
            Directory.Delete(skipped.Words);
            File.WriteAllText(skipped.Words,phrase);
            Thread.Sleep(25);
            skipped.Restore(skippedBackup);
            if(File.ReadAllText(skipped.Words)!=phrase)throw new Exception("Non-file favorites path was recorded as absent.");

            var failed=Fresh("failed");
            File.WriteAllText(failed.Safe("default.custom.yaml"),"before");
            File.WriteAllText(failed.Safe("unrelated.bin"),"untouched");
            Directory.CreateDirectory(failed.Safe("blocked.custom.yaml"));
            var bad=Archive(failed,"blocked",("default.custom.yaml","after"),("weasel.custom.yaml","new"),("cn_dicts/new/nested.yaml","new"),("miro_words.tsv","new words"),("blocked.custom.yaml","blocked"));
            Reject(()=>failed.Restore(bad));
            if(File.ReadAllText(failed.Safe("default.custom.yaml"))!="before"||
               File.Exists(failed.Safe("weasel.custom.yaml"))||File.Exists(failed.Words)||Directory.Exists(failed.Safe("cn_dicts/new"))||
               File.ReadAllText(failed.Safe("unrelated.bin"))!="untouched"||!Directory.Exists(failed.Safe("blocked.custom.yaml")))
                throw new Exception("Failed restore did not restore the exact previous files.");

            // An unknown pre-existing file not covered by Backup must not be
            // overwritten, nor may rollback delete it.
            var unknown=Archive(failed,"unknown",("weasel.custom.yaml","new"),("unrelated.bin","must not replace"));
            Thread.Sleep(25);
            Reject(()=>failed.Restore(unknown));
            if(File.Exists(failed.Safe("weasel.custom.yaml"))||File.ReadAllText(failed.Safe("unrelated.bin"))!="untouched")
                throw new Exception("Unbacked existing file was changed.");

            // Force failure after the absence marker has removed a phrase and
            // a bad state file has already been applied. Both must return.
            var words=Fresh("failed-favorites");
            File.WriteAllText(words.Words,phrase);
            string before=File.ReadAllText(words.State);
            var malformed=Archive(words,"malformed",("_state.json","null"),(WordsAbsentMarker,null));
            Reject(()=>words.Restore(malformed));
            if(File.ReadAllText(words.Words)!=phrase||File.ReadAllText(words.State)!=before)
                throw new Exception("Failed restore lost previous words or settings.");

            // Reset's extra deletes must also participate in rollback.
            var reset=Fresh("reset");
            File.WriteAllText(reset.Safe("default.custom.yaml"),"before");
            File.WriteAllText(reset.Words,phrase);
            string resetState=File.ReadAllText(reset.State);
            var badReset=Archive(reset,"reset-source",("_state.json","null"),(WordsAbsentMarker,null));
            File.Copy(badReset,Path.Combine(reset.Home,"original.zip"));
            Reject(()=>reset.Unmanage());
            if(File.ReadAllText(reset.Safe("default.custom.yaml"))!="before"||
               File.ReadAllText(reset.Words)!=phrase||File.ReadAllText(reset.State)!=resetState)
                throw new Exception("Failed reset did not restore deleted files.");

            var preinstall=new Manager(Path.Combine(dir.FullName,"uninstalled"));
            preinstall.Backup();
            if(Directory.Exists(preinstall.Root))throw new Exception("Backup created a data directory before installation.");
            Directory.CreateDirectory(preinstall.Root);
            Thread.Sleep(25);
            preinstall.Backup();
            if(Directory.EnumerateFileSystemEntries(preinstall.Root).Any())
                throw new Exception("Backup made an empty pre-install directory nonempty.");
        }finally{dir.Delete(true);}
    }
}
