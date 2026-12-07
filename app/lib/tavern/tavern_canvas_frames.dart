// The visible front-end blocks on the canvas. A template keeps the source
// inert in the conversation. A srcdoc gets its bridge before its own parser
// runs the first card script.
const tavernCanvasFramesJs = r'''
  var activeFront=null;
  function inFront(frame,fn){
    return function(){
      var previous=activeFront;activeFront=frame;
      try{return fn.apply(this,arguments);}finally{activeFront=previous;}
    };
  }
  function frontApi(w,frame){
    var api=w.TavernHelper={tavern_events:window.tavern_events};
    shared.forEach(function(k){
      var value=window[k];
      if(value===undefined||k==='$'||k==='jQuery')return;
      if(typeof value==='function'&&dsh.scripts[k]===value)value=inFront(frame,value);
      if(k==='Mvu'){
        value=Object.create(value);
        value.getCurrentMvuData=inFront(frame,value.getCurrentMvuData);
        value.replaceCurrentMvuData=inFront(frame,value.replaceCurrentMvuData);
      }
      w[k]=value;
      if(Object.prototype.hasOwnProperty.call(dsh.scripts,k))api[k]=value;
    });
    var context=Object.create(SillyTavern),events=context.eventSource={};
    Object.keys(SillyTavern.eventSource).forEach(function(k){events[k]=inFront(frame,SillyTavern.eventSource[k]);});
    context.getContext=w.getContext=api.getContext=function(){return context;};
    w.SillyTavern=api.SillyTavern=context;
    w.dsh=Object.create(dsh);w.dsh.scripts=Object.assign(Object.create(dsh.scripts),api);
    shareNames(w);
    if(window.dshJQueryFor)window.dshJQueryFor(w);
    closeGlobalWaits(frame._dshGlobalScope);
    var scope=frame._dshGlobalScope=globalWaitScope();
    w.waitGlobalInitialized=api.waitGlobalInitialized=w.dsh.scripts.waitGlobalInitialized=function(name){
      return waitForGlobal(name,scope).then(function(value){return name==='Mvu'&&w.Mvu?w.Mvu:value;});
    };
    frame._dshRelease=function(){
      closeGlobalWaits(scope);
      for(var k in on)on[k]=on[k].filter(function(h){return h.owner!==frame;});
      frame._dshTheme=null;
    };
    w.addEventListener('pagehide',frame._dshRelease,{once:true});
  }
  function releaseFronts(m){
    m.querySelectorAll('iframe[data-dsh-message]').forEach(function(f){if(f._dshRelease)f._dshRelease();});
  }
  // srcdoc runs this while still in <head>, before any card code. With
  // scripts off the parent installs the display hooks itself on load.
  dsh.openFront=function(w){
    var frame=w.frameElement;
    if(!frame||frame.ownerDocument!==document||!frame.hasAttribute('data-dsh-message'))return;
    var doc=w.document;
    watchReadingInput(w);
    var message=owner(frame);
    if(message)sight.frontMedia(message,doc);
    if(runScripts&&!frame.hasAttribute('sandbox'))frontApi(w,frame);
    var theme=doc.createElement('style');
    doc.head.insertBefore(theme,doc.head.firstChild);
    if(!themeWatcher){
      themeWatcher=new MutationObserver(syncFrontThemes);
      themeWatcher.observe(document.documentElement,{attributes:true,attributeFilter:['style']});
      window.addEventListener('resize',syncFrontThemes);
    }
    frame._dshTheme=theme;
    frontTheme(frame);
    function layout(){
      if(!frame.isConnected||!doc.body)return;
      if(dsh.loadFrontFonts)dsh.loadFrontFonts(doc);
      var pending=false;
      function fit(){
        pending=false;
        if(!frame.isConnected)return;
        var h=Math.ceil(Math.max(doc.body.scrollHeight,doc.body.getBoundingClientRect().bottom+w.scrollY));
        var px=Math.min(32767,Math.max(1,h))+'px';
        if(frame.style.height===px)return;
        var stay=nearBottom();
        frame.style.height=px;
        if(stay)toBottom();
      }
      function queue(){
        if(!pending){pending=true;w.requestAnimationFrame(fit);}
      }
      fit();
      if(w.ResizeObserver)new w.ResizeObserver(queue).observe(doc.body);
      w.addEventListener('load',queue);
      listenMenu(doc,w,function(){return owner(frame);});
      doc.addEventListener('click',function(ev){
        var link=ev.target.closest&&ev.target.closest('a[href]');
        if(!ev.defaultPrevented&&link&&link.getAttribute('href').charAt(0)!=='#'&&/^https?:$/.test(link.protocol)){
          ev.preventDefault();window.location.assign(link.href);
        }
      });
      if(lowPower)dshCalm(doc);
    }
    if(doc.readyState==='loading')doc.addEventListener('DOMContentLoaded',layout,{once:true});else layout();
  };
  function frontTheme(frame){
    var style=frame._dshTheme;
    if(!style)return;
    // WKWebView applies live zoom to the main document. An already mounted
    // srcdoc has its own root; the parent's style observer reaches it here.
    if(webKitTextZoom){
      var prop='-webkit-text-size-adjust',root=document.documentElement.style,zoom=root.getPropertyValue(prop);
      if(zoom&&root.getPropertyPriority(prop)==='important'&&style._dshTextZoom!==zoom){
        style.ownerDocument.documentElement.style.setProperty(prop,zoom,'important');
        style._dshTextZoom=zoom;
      }
    }
    var outer=getComputedStyle(frame),vars='';
    ['--dsh-text','--dsh-accent','--dsh-muted','--dsh-user','--dsh-quote','--dsh-emphasis','--dsh-scheme',
     '--SmartThemeBodyColor','--SmartThemeQuoteColor','--SmartThemeEmColor','--SmartThemeUnderlineColor',
     '--SmartThemeBorderColor','--mainFontSize'].forEach(function(k){vars+=k+':'+outer.getPropertyValue(k)+';';});
    var css=':root{'+vars+'--dsh-vh:'+(window.innerHeight/100)+'px}html,body{margin:0;padding:0}'+
      'body{display:flow-root;color:var(--dsh-text);font:'+outer.fontSize+'/'+outer.lineHeight+' '+outer.fontFamily+
      ';overflow-wrap:anywhere}img,video,svg{max-width:100%}button,input,select,textarea{color-scheme:var(--dsh-scheme)}'+
      (lowPower?'*,*::before,*::after{-webkit-backdrop-filter:none!important;backdrop-filter:none!important}':'');
    if(style.textContent!==css)style.textContent=css;
  }
  function syncFrontThemes(){chat.querySelectorAll('iframe[data-dsh-message]').forEach(frontTheme);}
  var themeWatcher;
  // Keep viewport-height lengths anchored to the outer viewport as the
  // frame itself grows. Quoted strings, URLs and comments are literal CSS.
  function frontVh(css){
    return css.replace(/\/\*[\s\S]*?\*\/|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|url\((?:\\.|[^)\\])*\)|(-?(?:\d*\.\d+|\d+))[dls]?vh(?![\w-])/gi,
      function(all,n,offset){
        if(n===undefined||(offset>0&&/[\w.-]/.test(css[offset-1])))return all;
        return 'calc(var(--dsh-vh) * '+n+')';
      });
  }
  function frontDocument(html,enabled){
    var doc=new DOMParser().parseFromString(html,'text/html');
    if(dsh.prepareFrontFonts)dsh.prepareFrontFonts(doc);
    doc.querySelectorAll('style').forEach(function(s){s.textContent=frontVh(s.textContent);});
    doc.querySelectorAll('[style]').forEach(function(el){el.setAttribute('style',frontVh(el.getAttribute('style')));});
    if(enabled){
      if(mvuWanted)doc.querySelectorAll('script').forEach(function(s){
        if(isMvuSrc(s.getAttribute('src')))s.remove();
        else if(s.type==='module'&&!s.hasAttribute('src'))s.textContent=withoutMvuImport(s.textContent);
      });
      var boot=doc.createElement('script');boot.textContent='parent.dsh.openFront(window)';
      doc.head.insertBefore(boot,doc.head.firstChild);
    }
    return '<!doctype html>'+doc.documentElement.outerHTML;
  }
  function mountFronts(m,root,scripts){
    var enabled=runScripts&&scripts!==false;
    (root||m).querySelectorAll('template[data-dsh-front]').forEach(function(source,i){
      if(!root&&!source.isConnected)return;
      function create(){
        var frame=document.createElement('iframe');
        frame.dataset.dshMessage=String(i);
        frame.name='TH-message--'+m.getAttribute('mesid')+'--'+i;
        frame.title=m.getAttribute('aria-label')||frame.name;
        if(!enabled){
          frame.setAttribute('sandbox','allow-same-origin');
          frame.onload=function(){if(frame.contentDocument)dsh.openFront(frame.contentWindow);};
        }
        frame.srcdoc=frontDocument(source.content.textContent,enabled);
        return frame;
      }
      if(sight.front&&(!root||m.contains(source)))sight.front(m,source,create);else source.after(create());
    });
  }
  function activateMessages(fresh,stay){
    var fronts=fresh.filter(function(m){return m.querySelector('template[data-dsh-front]');});
    function mount(){
      var keep=stay&&nearBottom();
      fronts.forEach(function(m){mountFronts(m);});
      if(keep)toBottom();
    }
    if(!runScripts){mount();return Promise.resolve();}
    var scripted=fresh.filter(function(m){return m.querySelector('script');});
    if(!fronts.length&&!scripted.length)return Promise.resolve();
    if(scripted.length)scripted.forEach(mark);
    if(loaded&&fronts.concat(scripted).some(function(m){return floorOf(m.dataset.node)<0;}))reload();
    function go(){
      mount();
      if(scripted.length)runIn(scripted);
    }
    return messageReady().then(go,go);
  }
''';
