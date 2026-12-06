// What keeps a card's heavy pages light on a phone (整页画布 and islands):
// messages out of sight skipped and paused, 酒馆设置 › 显示 › 省电渲染's calmer
// styles, and an opt-in frame log for measuring on a device.

/// The frame log: built with `--dart-define=DSH_TAVERN_PERF=true`, the canvas
/// and each island count their frames, and every 5 s the app prints a
/// `[tavern-perf]` line ([tavernPerfLine]), which `adb logcat` shows.
const tavernPerfLog = bool.fromEnvironment('DSH_TAVERN_PERF');

/// 省电渲染's CSS: no backdrop blur anywhere, a card's `!important` too.
const tavernCalmCss = '*,*::before,*::after{-webkit-backdrop-filter:none!important;backdrop-filter:none!important;}';

/// 省电渲染's pass over the page's styles, `dshCalm(root)`: in each style sheet
/// not seen yet (keyframes and @media inside too) and in the inline styles
/// under [root] (the whole page when none), backdrop blur goes, a filter's
/// blur() goes (its other functions stay) and an endless animation plays once.
const tavernCalmJs = r'''
function dshCalm(root){
  var seen=dshCalm.seen||(dshCalm.seen=new WeakSet());
  function fix(s){
    if(s.backdropFilter&&s.backdropFilter!=='none')s.backdropFilter='none';
    if(/blur\(/.test(s.filter))s.filter=s.filter.replace(/blur\([^)]*\)/g,'').trim()||'none';
    if(/infinite/.test(s.animationIterationCount))s.animationIterationCount=s.animationIterationCount.replace(/infinite/g,'1');
  }
  function rules(list){for(var i=0;i<list.length;i++){var r=list[i];if(r.style)fix(r.style);if(r.cssRules)rules(r.cssRules);}}
  var doc=root&&root.nodeType===9?root:document;
  [].forEach.call(doc.styleSheets,function(sheet){
    if(seen.has(sheet))return;seen.add(sheet);
    // Another origin's (a web font's) cannot be read.
    try{rules(sheet.cssRules);}catch(e){}
  });
  [].forEach.call((root||document).querySelectorAll('[style*="blur"],[style*="infinite"]'),function(el){fix(el.style);});
}
''';

/// The canvas's hold on a message's own page styles, `dshScope(m)`: a card or
/// preset page written for a frame of its own styles `html`, `body` and
/// `:root`; on the canvas they would reach the whole chat (its
/// `body{overflow:hidden}` stopping the chat from scrolling). In each style
/// sheet under [m] (a message, or its text) not seen yet, those selectors are
/// made the message's text.
const tavernScopeJs = r'''
function dshScope(m){
  var box=m.classList.contains('mes_text')?m:m.querySelector('.mes_text');if(!box)return;
  var seen=dshScope.seen||(dshScope.seen=new WeakSet());
  var id=box.dataset.dshScope||(box.dataset.dshScope=String(dshScope.next=(dshScope.next||0)+1));
  var at='.mes_text[data-dsh-scope="'+id+'"]';
  // The page's root, as an element name (not a ::part(body) argument), and
  // `html body` / `html > body` / `:root body`, which are one root here.
  var chain=/(^|[\s,>+~(])(?:html|:root)\s*>?\s*(?=body(?![\w-]))/gi;
  var top=/(^|[\s,>+~]|(?<!::part)\()(?:html|body|:root)(?=$|[\s,>+~.#:\[)])/gi;
  function rules(list){
    for(var i=0;i<list.length;i++){
      var r=list[i],sel=r.selectorText;
      if(sel){
        var scoped=sel.replace(chain,'$1').replace(top,'$1'+at);
        if(scoped!==sel)r.selectorText=scoped;
      }
      if(r.cssRules)rules(r.cssRules);
    }
  }
  [].forEach.call(box.querySelectorAll('style'),function(s){
    if(!s.sheet||seen.has(s.sheet))return;seen.add(s.sheet);
    try{rules(s.sheet.cssRules);}catch(e){}
  });
}
''';

/// The canvas's watch on its messages, `dshOffscreen()`: one
/// IntersectionObserver, a screen's margin above and below. A message out of
/// that is marked `dsh-off` (the page's CSS skips drawing it and pauses its
/// animations), and its playing video and audio pause, to go on when it is
/// back. [watch] (m, tail): a tail message (the latest, for scrolling to the
/// bottom) is always drawn; a message not heard of yet counts as out of sight.
const tavernOffscreenJs = r'''
function dshOffscreen(){
  function rowEntries(es){
    es.forEach(function(e){
      var m=e.target;
      if(!m._dshWatched)return;
      m._dshIn=e.isIntersecting;place(m);
    });
  }
  var io=new IntersectionObserver(rowEntries,{rootMargin:'100% 0px'});
  function place(m){
    var off=!m._dshTail&&!m._dshIn;
    if(m.classList.contains('dsh-off')===off)return;
    m.classList.toggle('dsh-off',off);
    media(m,off);
    m.querySelectorAll('iframe[data-dsh-message]').forEach(function(f){
      if(f.contentDocument)media(f.contentDocument,off);
    });
  }
  function pause(v){if(!v.paused){v.pause();v._dshPaused=true;}}
  function media(root,off){
    root.querySelectorAll('video,audio').forEach(function(v){
      if(off)pause(v);
      else if(v._dshPaused){v._dshPaused=false;v.play().catch(function(){});}
    });
  }
  // Keep a measured slot in the story when a front-end document goes out
  // of sight. Only nearby slots compete for a browsing context.
  var frontIo,near=new Set(),live=new Set(),queued=false,watchScroll=false;
  var limit=8;
  function drop(slot){
    live.delete(slot);
    var frame=slot._dshFrame;if(!frame)return;
    slot._dshFrame=null;
    var height=slot.getBoundingClientRect().height||parseFloat(frame.style.height)||160;
    slot.style.height=height+'px';
    if(frame._dshRelease)frame._dshRelease();
    frame.remove();
  }
  function schedule(){
    if(!queued){queued=true;requestAnimationFrame(drawFronts);}
  }
  function drawFronts(){
    queued=false;
    var middle=window.innerHeight/2;
    var candidates=[];
    near.forEach(function(slot){
      if(!slot.isConnected){near.delete(slot);return;}
      var rect=slot.getBoundingClientRect();
      candidates.push([slot,Math.max(0,rect.top-middle,middle-rect.bottom)]);
    });
    candidates.sort(function(a,b){return a[1]-b[1];});
    var chosen=new Set(candidates.slice(0,limit).map(function(x){return x[0];}));
    live.forEach(function(slot){if(!chosen.has(slot))drop(slot);});
    chosen.forEach(function(slot){
      if(live.has(slot))return;
      var frame=slot._dshCreate();
      frame.style.height=slot.style.height;
      slot._dshFrame=frame;slot.appendChild(frame);slot.style.height='';
      live.add(slot);
    });
    // On very short blocks, all eight can change rank inside one observer
    // margin. Normal scrolling needs only intersection notifications.
    var overflow=candidates.length>limit;
    if(overflow!==watchScroll){
      watchScroll=overflow;
      if(overflow)window.addEventListener('scroll',schedule,{passive:true});
      else window.removeEventListener('scroll',schedule);
    }
  }
  function front(m,source,create){
    if(!frontIo)frontIo=new IntersectionObserver(function(entries){
      entries.forEach(function(e){
        if(e.isIntersecting&&e.target._dshCreate)near.add(e.target);else near.delete(e.target);
      });
      drawFronts();
    },{rootMargin:'160px 0px'});
    var slot=document.createElement('div');
    slot.style.height='160px';slot._dshCreate=create;
    (m._dshSlots||(m._dshSlots=[])).push(slot);
    source.after(slot);frontIo.observe(slot);
  }
  return {
    frontMedia:function(m,doc){
      if(m.classList.contains('dsh-off'))media(doc,true);
      doc.addEventListener('play',function(e){
        if(m.classList.contains('dsh-off')&&(e.target.localName==='audio'||e.target.localName==='video'))pause(e.target);
      },true);
    },
    front:front,
    watch:function(m,tail){
      m._dshTail=tail;
      if(!m._dshWatched){
        // A refresh can reuse this very element. Deliver queued records to
        // their still-watched owners before starting this watch afresh.
        if(m._dshWatched===false){rowEntries(io.takeRecords());m._dshIn=false;}
        m._dshWatched=true;io.observe(m);
      }
      place(m);
    },
    unwatch:function(m){
      m._dshWatched=false;io.unobserve(m);
      if(m._dshSlots){
        m._dshSlots.forEach(function(slot){
          frontIo.unobserve(slot);near.delete(slot);drop(slot);slot._dshCreate=null;
        });
        m._dshSlots=null;schedule();
      }
    }
  };
}
''';

/// The frame log's counter, `dshPerf(post, more)`: frames by
/// requestAnimationFrame, those over 50 ms long, the longest; every 5 s
/// posted as {type:'perf', span, frames, long, worst} with what [more]
/// adds. Nothing is posted for a span with no frames (the page out of
/// sight), and a gap over a second is a pause, not a frame.
const tavernPerfJs = r'''
function dshPerf(post,more){
  var frames=0,long=0,worst=0,last=0,from=performance.now();
  function tick(t){
    var d=t-last;
    if(last&&d<1000){frames++;if(d>50)long++;if(d>worst)worst=d;}
    last=t;requestAnimationFrame(tick);
  }
  requestAnimationFrame(tick);
  setInterval(function(){
    var now=performance.now();
    if(frames)post(Object.assign({type:'perf',span:Math.round(now-from),frames:frames,long:long,worst:Math.round(worst)},more()));
    frames=long=worst=0;from=now;
  },5000);
}
''';

/// One `[tavern-perf]` line for a page's report ([tavernPerfJs]): [page]
/// names it (canvas, or an island's id).
String tavernPerfLine(String page, Map<Object?, Object?> data, {required bool lowPower}) {
  int n(String key) => switch (data[key]) {
    final num v => v.round(),
    _ => 0,
  };
  final span = n('span');
  final fps = span == 0 ? 0 : n('frames') * 1000 / span;
  final messages = data.containsKey('mes') ? ' mes=${n('mes')} off=${n('off')}' : '';
  return '[tavern-perf] $page ${(span / 1000).toStringAsFixed(1)}s frames=${n('frames')} '
      'fps=${fps.toStringAsFixed(1)} long=${n('long')} worst=${n('worst')}ms$messages lowPower=$lowPower';
}
