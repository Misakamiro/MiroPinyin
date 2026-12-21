using System.IO;
using System.Text.Json.Nodes;
namespace Miro;

public sealed partial class Manager {
    static readonly string[] EditableFiles=["default","weasel","rime_ice"];

    internal JsonObject Documents(){
        var result=new JsonObject();
        foreach(var key in EditableFiles)result[key]=ReadPatch(Safe(key+".custom.yaml")).Root.DeepClone();
        return result;
    }

    static void MergeChanges(JsonObject current,JsonObject before,JsonObject after){
        foreach(var name in before.Select(x=>x.Key).Except(after.Select(x=>x.Key)))current.Remove(name);
        foreach(var (key,value) in after){
            if(before.ContainsKey(key)&&JsonNode.DeepEquals(before[key],value))continue;
            if(current[key] is JsonObject target&&value is JsonObject next)
                MergeChanges(target,before[key] as JsonObject??new JsonObject(),next);
            else current[key]=value?.DeepClone();
        }
    }

    internal void MergeEditor(Dictionary<string,string> edits,JsonObject original,JsonObject draft){
        if(!JsonNode.DeepEquals(original,Documents()))throw new InvalidDataException("配置已在其他程序中更改，请重新载入后再应用。");
        foreach(var key in EditableFiles){
            var filename=key+".custom.yaml";
            var initial=original[key]!.AsObject();
            if(draft[key] is not JsonObject document||document["patch"] is not JsonObject patch)throw new InvalidDataException(filename+" 缺少有效的 patch。");
            if(key=="default"&&patch["menu/page_size"] is JsonNode count&&(!int.TryParse(count.ToString(),out var number)||number<1||number>9))throw new InvalidDataException("每页候选数应为 1 至 9。");
            if(!edits.ContainsKey(filename)&&JsonNode.DeepEquals(initial,document))continue;
            var result=edits.TryGetValue(filename,out var text)?JsonNode.Parse(text)!.AsObject():initial.DeepClone().AsObject();
            MergeChanges(result,initial,document);
            edits[filename]=result.ToJsonString(Json);
        }
    }

    internal static void TestEditor(Manager test){
        var before=test.Documents();var after=before.DeepClone().AsObject();
        var style=after["weasel"]!["patch"]!.AsObject();
        var draftLayout=(style["style/layout"]??=new JsonObject()).AsObject();
        draftLayout["candidate_spacing"]=23;
        draftLayout["custom_key"]="keep";
        var edits=new Dictionary<string,string>{{"weasel.custom.yaml","{\"patch\":{\"style/layout\":{\"spacing\":7}}}"}};
        test.MergeEditor(edits,before,after);
        var layout=JsonNode.Parse(edits["weasel.custom.yaml"])!["patch"]!["style/layout"]!;
        if(layout["spacing"]!.ToString()!="7"||layout["custom_key"]!.ToString()!="keep"||layout["candidate_spacing"]!.ToString()!="23")throw new Exception("Editor merge failed");
        var removed=layout.DeepClone().AsObject();
        removed.Remove("spacing");
        var current=layout.DeepClone().AsObject();
        MergeChanges(current,layout.AsObject(),removed);
        if(current.ContainsKey("spacing")||current["custom_key"]?.ToString()!="keep")throw new Exception("Explicit delete failed");
        try{test.MergeEditor(edits,after,before);throw new Exception("Stale draft accepted");}catch(InvalidDataException){}
        var options=test.Load();
        test.Apply(options,before,after).GetAwaiter().GetResult();
        var persisted=test.Documents()["weasel"]!["patch"]!["style/layout"]!;
        if(persisted["candidate_spacing"]?.ToString()!="23"||persisted["custom_key"]?.ToString()!="keep")throw new Exception("Editor persistence failed");
    }
}
