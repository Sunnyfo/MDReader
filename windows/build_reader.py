# 生成 Windows 版 reader.html：内联 marked.js + 适配本地 HTTP 服务模式（多标签）
import os
root = "/Users/Zhuanz/WorkBuddy/2026-09-20-22-58-54/MDReader"
tpl_path = os.path.join(root, "reader_template.html")
marked_path = os.path.join(root, "build", "marked_min.js")
out_path = "/Users/Zhuanz/WorkBuddy/2026-09-20-22-58-54/MDReader-win/reader.html"

tpl = open(tpl_path, encoding="utf-8").read()
marked = open(marked_path, encoding="utf-8").read()

html = tpl.replace("/*__MARKED_PLACEHOLDER__*/", marked)

# 窗口文案适配 Windows
html = html.replace('<button class="btn" id="revealBtn" disabled>在 Finder 显示</button>',
                    '<button class="btn" id="revealBtn" disabled>打开文件夹</button>')

# reveal 走本地服务端 /api/reveal
html = html.replace(
    "revealBtn.onclick=function(){ if(currentPath) post({type:'reveal',path:currentPath}); };",
    "revealBtn.onclick=function(){ if(currentPath) window.revealFile(currentPath); };")

# 顶部加“关闭本页”按钮（只关当前标签，不影响其他文件）
html = html.replace(
    '    <button class="btn icon" id="themeBtn" title="切换主题">🌗</button>',
    '    <button class="btn icon" id="themeBtn" title="切换主题">🌗</button>\n'
    '    <button class="btn icon" id="exitBtn" title="关闭本页">✕</button>')

# 注入桥接脚本（同时兼容“本地服务模式”与“Neutralino 内嵌模式”）
# 多标签：每个文件独占 /doc/<token> 路径，按 token 拉取对应内容
inject = r'''
<script>
window.revealFile=function(p){
  if(!p) return;
  if(window.Neutralino){
    try{ var d=p.replace(/[\\/][^\\/]*$/,'') ; Neutralino.os.open(d); }catch(e){}
    return;
  }
  fetch('/api/reveal',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({path:p})}).catch(function(){});
};
window.exitApp=function(){
  if(window.Neutralino){ try{ Neutralino.app.exit(); }catch(e){} return; }
  fetch('/api/exit').catch(function(){});
};
window.closeTab=function(){
  if(window.Neutralino){ window.exitApp(); return; }
  window.close();
  // 浏览器通常禁止脚本关闭非脚本打开的标签，兜底跳到空白页
  setTimeout(function(){ try{ location.replace('about:blank'); }catch(e){} }, 200);
};
(function(){
  var exitBtn=document.getElementById('exitBtn');
  if(exitBtn) exitBtn.onclick=function(){ window.closeTab(); };
  if(window.Neutralino){ return; }
  // 从 URL 解析本标签对应的文件 token
  var id=(location.pathname.match(/\/doc\/([a-zA-Z0-9]+)/)||[])[1];
  if(!id){ var mm=location.search.match(/[?&]id=([a-zA-Z0-9]+)/); if(mm) id=mm[1]; }
  if(id){
    fetch('/api/content?id='+encodeURIComponent(id))
      .then(function(r){ return r.ok ? r.json() : null; })
      .then(function(d){ if(d) window.__mdLoad([d.text||'', d.name||'', d.path||'']); })
      .catch(function(e){ console.error(e); });
  }
})();
</script>
'''
html = html.replace('</body>', inject + '\n</body>')

open(out_path, "w", encoding="utf-8").write(html)
print("reader.html written:", len(html), "bytes")
