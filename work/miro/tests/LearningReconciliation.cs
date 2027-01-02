using System.IO;

namespace Miro;

public sealed partial class Manager {
    internal static void TestLearningReconciliation(){
        var fixture=Directory.CreateTempSubdirectory("Miro-Learning-Reconcile-");
        try{
            var manager=new Manager(fixture.FullName);
            Directory.CreateDirectory(manager.Root);
            var path=manager.Safe(ChoiceFile);
            var pending=path+".pending";
            var previous=path+".previous";
            var now=DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            string old=$"active-generation\nni\t你\t3\t0\t{now}\n";
            string latest=$"active-generation\nni\t你\t4\t0\t{now}\nhao\t好\t3\t0\t{now}\n";
            Put(path,old);
            Put(pending,$"stale-generation\nni\t你\t4\t0\t{now}\n");
            var view=manager.Learning();
            manager.ForgetChoices(view.version,"ni","你");
            if(File.Exists(pending)||manager.Learning().rows.Length!=0||!Inventory(manager.Root,true).ContainsKey(ChoiceFile))
                throw new Exception("Stale pending blocked migration or resurrected forgotten record");
            Put(path,old);Put(pending,latest);
            using(manager.ChoicesLock()){
                try{Inventory(manager.Root,true);throw new Exception("Migration bypassed active learning writer");}
                catch(InvalidOperationException){}
            }
            if(File.ReadAllText(path)!=old||!File.Exists(pending))throw new Exception("Active writer data modified");
            Inventory(manager.Root,true);
            if(File.Exists(pending)||File.ReadAllText(path)!=latest||manager.Learning().rows.Length!=2)
                throw new Exception("Migration discarded valid current generation");
            // Missing active file is recoverable after the legacy rename
            // fallback interrupted between old-file and new-file moves.
            File.Move(path,previous);
            Put(pending,$"stale-generation\nni\t你\t9\t0\t{now}\n");
            Inventory(manager.Root,true);
            if(File.Exists(previous)||File.Exists(pending)||File.ReadAllText(path)!=latest)
                throw new Exception("Legacy previous-generation recovery failed");
            Put(pending,"active-generation\nincomplete");
            Inventory(manager.Root,true);
            var recovery=Directory.GetFiles(manager.Root,ChoiceFile+".recovery-*").Single();
            if(File.Exists(pending)||File.ReadAllText(path)!=latest||File.ReadAllText(recovery)!="active-generation\nincomplete")
                throw new Exception("Damaged pending was published or not preserved");
            if(!Inventory(manager.Root,true).ContainsKey(Path.GetFileName(recovery))||Inventory(manager.Root).ContainsKey(Path.GetFileName(recovery)))
                throw new Exception("Quarantined learning was not migrated exclusively as recovery data");
            var next=new Manager(Path.Combine(fixture.FullName,"staged"));
            CopyLearning(manager.Root,next,false);
            if(File.ReadAllText(next.Safe(Path.GetFileName(recovery)))!="active-generation\nincomplete"||next.Learning().rows.Length!=2)
                throw new Exception("Quarantined bytes were lost or incorrectly activated");
            manager.ForgetChoices(manager.Learning().version,null,null);
            if(File.Exists(recovery)||manager.Learning().hasData)
                throw new Exception("Explicit clear retained learning recovery data");
            File.Delete(path);Put(pending,latest);
            Inventory(manager.Root,true);
            if(File.Exists(pending)||File.ReadAllText(path)!=latest)
                throw new Exception("First pending generation was not recovered");
            File.AppendAllText("check.log","PASS stale, active, first, damaged and previous learning generations\n");
        }finally{fixture.Delete(true);}
    }
}
