using System.IO;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using YamlDotNet.Core;
using YamlDotNet.RepresentationModel;

namespace Miro;

public sealed partial class Manager {
    // Keep the patch attached so Weasel's customization metadata survives the write.
    internal static string Patch(JsonObject patch)=>patch.Root.ToJsonString(Json);
    internal static JsonObject ReadPatch(string path){
        try{
            var text=File.Exists(path)?File.ReadAllText(path,new UTF8Encoding(false,true)):"";
            var yaml=new YamlStream();
            yaml.Load(new StringReader(text));
            if(yaml.Documents.Count>1)throw new InvalidDataException();
            int remaining=100000;
            JsonNode? ConvertNode(YamlNode node,int depth){
                if(depth>60||--remaining<0||!node.Anchor.IsEmpty)throw new InvalidDataException();
                if(node is YamlMappingNode map){
                    var obj=new JsonObject();
                    foreach(var pair in map.Children){
                        if(pair.Key is not YamlScalarNode key||key.Value is null or "<<")throw new InvalidDataException();
                        obj.Add(key.Value,ConvertNode(pair.Value,depth+1));
                    }
                    return obj;
                }
                if(node is YamlSequenceNode seq){
                    var array=new JsonArray();
                    foreach(var child in seq.Children)array.Add(ConvertNode(child,depth+1));
                    return array;
                }
                if(node is not YamlScalarNode value)throw new InvalidDataException();
                var s=value.Value;
                if(value.Style==ScalarStyle.Plain && value.Tag.IsEmpty){
                    if(s is null or "" or "~" or "null" or "Null" or "NULL")return null;
                    if(bool.TryParse(s,out var b))return JsonValue.Create(b);
                    if(System.Text.RegularExpressions.Regex.IsMatch(s,@"^-?(0|[1-9]\d*)(\.\d+)?([eE][+-]?\d+)?$"))
                        return JsonNode.Parse(s);
                }
                return JsonValue.Create(s);
            }
            var doc=yaml.Documents.Count==0?null:ConvertNode(yaml.Documents[0].RootNode,0);
            var root=doc?.AsObject()??new JsonObject();
            if(root["patch"] is null)root["patch"]=new JsonObject();
            return root["patch"]!.AsObject();
        }catch(YamlException e){
            throw new InvalidDataException($"{Path.GetFileName(path)} 第 {e.Start.Line} 行附近的格式有问题，原配置已保留。请检查缩进或重复的设置项。",e);
        }catch(Exception e)when(e is InvalidOperationException or InvalidDataException or ArgumentException or JsonException){
            throw new InvalidDataException($"{Path.GetFileName(path)} 包含无法安全合并的设置，未改动原文件。请检查是否存在多个文档、锚点或非映射的 patch。",e);
        }
    }
}
