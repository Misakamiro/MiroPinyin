using System.IO;

namespace Miro;

public sealed partial class Manager {
    // Match the native candidate window's OPEN_ALWAYS / share-none handle.
    // Do not remove this separate lock file: deleting it would allow a second
    // writer to open a new inode/file object while the first still owns it.
    static FileStream AcquireWords(string path){
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        for(int retry=0;;retry++){
            try{return new FileStream(path+".lock",FileMode.OpenOrCreate,FileAccess.ReadWrite,FileShare.None);}
            catch(IOException e)when(retry<20&&(e.HResult&0xffff) is 32 or 33){Thread.Sleep(25);}
        }
    }
    static string ReadWordsAt(string path){
        try{return File.ReadAllText(path);}
        catch(FileNotFoundException){return "";}
    }
    static void SaveWordsAt(string path,string expected,IEnumerable<string> entries){
        var rows=entries.Distinct().ToArray();
        using var gate=AcquireWords(path);
        if(!string.Equals(ReadWordsAt(path),expected,StringComparison.Ordinal))
            throw new InvalidOperationException("\u77ed\u8bed\u5df2\u5728\u5176\u4ed6\u7a97\u53e3\u66f4\u6539\uff0c\u8bf7\u91cd\u65b0\u52a0\u8f7d\u3002");
        // Put uses a unique same-directory temp and checked atomic replacement.
        Put(path,rows.Length==0?"":string.Join(Environment.NewLine,rows)+Environment.NewLine);
    }
    internal void SaveWords(string expected,IEnumerable<string> entries)=>SaveWordsAt(Words,expected,entries);

    internal void TestWordsPersistence(){
        if(!Testing)throw new InvalidOperationException("Only isolated tests may use this fixture.");
        var dir=Directory.CreateTempSubdirectory("Miro-Words-Test-");
        var file=Path.Combine(dir.FullName,"miro_words.tsv");
        try{
            SaveWordsAt(file,"",["first\tfirst\t10"]);
            string old=ReadWordsAt(file),native=old+"native\tnative\t100\n";
            Task blocked;
            using(var gate=AcquireWords(file)){
                using var started=new ManualResetEventSlim();
                blocked=Task.Run(()=>{
                    started.Set();
                    try{SaveWordsAt(file,old,["ui\tui\t10"]);}
                    catch(InvalidOperationException){return;}
                    throw new Exception("Stale phrase editor was accepted");
                });
                if(!started.Wait(2000))throw new Exception("Phrase writer not started");
                // Emulate the native writer changing the file while holding the
                // shared lock. The UI must compare only after obtaining it.
                Put(file,native);
            }
            blocked.GetAwaiter().GetResult();
            if(ReadWordsAt(file)!=native)throw new Exception("Native favorite was lost");
            SaveWordsAt(file,native,["ui\tui\t10","ui\tui\t10"]);
            if(File.ReadAllLines(file).Length!=1||!ReadWordsAt(file).StartsWith("ui\tui\t10"))
                throw new Exception("Phrase replacement failed");
            SaveWordsAt(file,ReadWordsAt(file),[]);
            if(new FileInfo(file).Length!=0)throw new Exception("Could not clear phrases");
        }finally{dir.Delete(true);}
    }
}
