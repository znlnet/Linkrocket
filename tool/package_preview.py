from pathlib import Path
import base64,json,gzip,subprocess,os
portable=os.getenv('LINKROCKET_PORTABLE')=='1'
web=Path('build/web')
sdk=Path(os.environ['FLUTTER_ROOT'])
fonts=sdk/'bin/cache/artifacts/material_fonts'
cache=Path('build/preview-cache')
cache.mkdir(parents=True,exist_ok=True)
d={}
def embed(path,b):
    d[path]=base64.b64encode(gzip.compress(b,compresslevel=7,mtime=0)).decode()
ui=Path('lib/features/linkrocket')
texts=''.join(a.read_text() for a in [*ui.glob('*.dart'),Path('lib/preview.dart')])
texts+='个人朋友家用线路北京上海深圳杭州高速自动机场流量广州韩国澳大利亚英国印度阿联酋南非欧洲越南泰国法国西班牙延迟北京首尔硅谷台湾台湾澳门圣何塞悉尼备用主线东京我的日本香港美国新加坡洛杉矶德国伦敦法兰克福加拿大家庭公司网络学校用户工作专用家庭服务器测试高速专线联通移动电信号套餐流量无限标准港澳台广州本地海外朋友联系用户名称篮球软路由…·—，。！？①②③↓↑密码节点列表清空未知•〇切换线路火箭智能分流正常成功失败通知拒绝打开仅自己和朋友使用粘贴刷新无可用安全路由连接导入备份节点一二三四五六七八九十主力常用示例体验'
if portable:
    texts+=Path('lib/portable.dart').read_text()+''.join(f.read_text() for f in Path('portable').glob('*.go'))
    texts+=bytes(x for i in range(0xb0,0xf8) for j in range(0xa1,0xff) for x in (i,j)).decode('gb2312',errors='ignore')
    texts+=''.join(chr(i) for i in range(0x3000,0x3100))
(cache/'glyphs').write_text(''.join(sorted(set(t for t in texts if ord(t)>127))))
manifest=[{'family':'MaterialIcons','fonts':[{'asset':'fonts/MaterialIcons-Regular.otf'}]}]
for fam in ['RocketCN','Roboto']:
    filelist=[]
    for wt,name in [(400,'Regular'),(700,'Bold')]:
        asset='fonts/'+fam+str(wt)+('.otf' if fam=='RocketCN' else '.ttf')
        if fam=='RocketCN':
            path=cache/Path(asset).name
            subprocess.run(['pyftsubset','/usr/share/fonts/opentype/noto/NotoSansCJK-'+name+'.ttc','--font-number=2','--text-file='+str(cache/'glyphs'),'--output-file='+str(path),'--no-hinting'],check=True)
        else:path=fonts/('Roboto-'+name+'.ttf')
        embed(asset,path.read_bytes())
        filelist.append({'asset':asset,'weight':wt})
    manifest.append({'family':fam,'fonts':filelist})
embed('FontManifest.json',json.dumps(manifest).encode())
for file in ['fonts/MaterialIcons-Regular.otf','AssetManifest.bin.json','AssetManifest.bin','NOTICES']:
    if (web/'assets'/file).exists():embed(file,(web/'assets'/file).read_bytes())
for p in (web/'assets/packages/circle_flags/assets/svg').glob('*.svg'):embed(p.relative_to(web/'assets').as_posix(),p.read_bytes())
for file in ['canvaskit/canvaskit.wasm','canvaskit/canvaskit.js','main.dart.js']:
    embed(file,(web/file).read_bytes())
out='''<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8"><meta name="description" content="Offline Linkrocket UI demo based on Hiddify App 5.9.15. Modified 2026-12-26. https://github.com/hiddify/hiddify-app"><title>Linkrocket · 交互预览</title>
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
<style>html,body{margin:0;height:100%;background:#f8f8ff}#load{position:fixed;inset:0;display:grid;place-content:center;justify-items:center;gap:18px;color:#202030;font:700 25px system-ui}#mark{width:52px;height:52px;box-shadow:0 8px 32px #7a51ff48,inset 0 0 0 3px #c5b6ff;border-radius:50%;background:linear-gradient(150deg,#c999ff,#5925ff);color:white;display:grid;place-items:center}</style></head><body>
<div id="load"><div id="mark">⏻</div>Linkrocket</div>
<script>
const assets='''+json.dumps(d,separators=(',',':'))+''';
async function unpack(key){
const bits=atob(assets[key]); const raw=new Uint8Array(bits.length);
for(let i=0;i<bits.length;i++)raw[i]=bits.charCodeAt(i);
return new Response(new Blob([raw]).stream().pipeThrough(new DecompressionStream('gzip'))).arrayBuffer();
}
window.fetch=async function(input,init){
const url=typeof input==='string'?input:input.url||String(input);
if(url.startsWith('blob:')||url.startsWith('data:'))return orig(input,init);
if(url.endsWith("canvaskit.wasm"))return new Response(await unpack("canvaskit/canvaskit.wasm"),{headers:{"Content-Type":"application/wasm"}});
const path=decodeURI(url.split(/[?#]/,1)[0]);
const key=path.includes('packages/circle_flags/assets/svg/')?path.slice(path.indexOf('packages/circle_flags/assets/svg/')):path.replace(/^assets/,'/assets').split('/assets/').slice(1).join('/assets/')||path;
if(!Object.hasOwn(assets,key)){console.warn('No bundled asset',key); return new Response('',{status:404});}
return new Response(await unpack(key),{headers:{'Content-Type':key.endsWith('json')?'application/json':'application/octet-stream'}});
};
async function boot(){
const [kit,wasm,js]=await Promise.all(['canvaskit/canvaskit.js','canvaskit/canvaskit.wasm','main.dart.js'].map(unpack));
const text=new TextDecoder();
const factory=Function(text.decode(kit).replaceAll('import.meta.url',JSON.stringify(location.href)).replace('export default CanvasKitInit;', 'return CanvasKitInit;'))();
window.flutterCanvasKit=await factory({wasmBinary:new Uint8Array(wasm),locateFile:p=>p});
window.flutterCanvasKitLoaded=Promise.resolve(window.flutterCanvasKit);
window._flutter={loader:{didCreateEngineInitializer:async initializer=>{
const runner=await initializer.initializeEngine({renderer:'canvaskit',fontFallbackBaseUrl:'./fonts/'});await runner.runApp();
}}};
window.addEventListener('flutter-first-frame',()=>document.getElementById('load')?.remove());
const el=document.createElement('script');el.textContent=text.decode(js);document.body.appendChild(el);
}
boot().catch(err=>{console.error(err);document.getElementById('load').textContent='请在新版 Chrome、Edge 或 Safari 中打开预览。';});
</script>
'''.replace('window.fetch=async','const orig=window.fetch.bind(window);window.fetch=async')
for file in [Path('/usr/share/doc/fonts-noto-cjk/copyright'),fonts/'Roboto_LICENSE.txt',fonts/'MaterialIcons_LICENSE.txt',sdk/'LICENSE',Path('hiddify-core/LICENSE.md'),Path('LICENSE.md'),Path('third_party/circle_flags/LICENSE')]:
    out+='<script type="text/plain">'+file.read_text().replace('</script','<\\/script')+'</script>\n'
if portable:
    out=out.replace("Linkrocket · 交互预览","Linkrocket").replace("打开预览","打开控制窗口")
    out=out.replace("const assets=", """
window.rocketSession=location.hash.slice(1)||sessionStorage.getItem('rocket-id')||'';
history.replaceState(null,'','/');
sessionStorage.setItem('rocket-id',window.rocketSession);
window.addEventListener('pagehide',()=>orig('/rpc',{method:'POST',keepalive:true,
headers:{'Authorization':'Bearer '+window.rocketSession,'Content-Type':'application/json'},
body:JSON.stringify({op:'leave'})}).catch(()=>{}));
const assets=""").replace("if(url.startsWith('blob:')", "if(url===location.origin+'/rpc'||url==='/rpc')return orig(input,init);\nif(url.startsWith('blob:')")
target=Path('portable/ui.html' if portable else 'Linkrocket-Preview.html')
target.write_text(out+'</body></html>')
