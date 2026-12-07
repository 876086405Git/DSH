/// Shared synchronous display pipeline for the canvas and a story-reading island.
const tavernDisplayFormatJs = r'''
  function dig(v,path){
    if(!path)return undefined;
    for(var i=0;i<path.length;i++){
      if(v===null||typeof v!=='object'||!Object.prototype.hasOwnProperty.call(v,path[i]))return undefined;
      v=v[path[i]];
    }
    return v;
  }
  function macroPath(p){
    var out=[],ok=true;
    String(p).trim().split('.').forEach(function(seg){
      var m=/^([^\[\]]*)((?:\[\d+\])*)$/.exec(seg);
      if(!m||(m[1]===''&&!m[2])){ok=false;return;}
      if(m[1]!=='')out.push(m[1]);
      m[2].replace(/\[(\d+)\]/g,function(all,n){out.push(+n);return all;});
    });
    return ok&&out.length?out:null;
  }
  function noDollar(v){
    if(Array.isArray(v))return v.map(noDollar);
    if(v&&typeof v==='object'){var o={};for(var k in v)if(k.charAt(0)!=='$')o[k]=noDollar(v[k]);return o;}
    return v;
  }
  function yamlScalar(v){
    if(v===null||v===undefined)return 'null';
    if(typeof v==='number'||typeof v==='boolean')return String(v);
    var s=String(v);
    if(s===''||/^\s|\s$|^[-?:,\[\]{}#&*!|>'"%@`]|: | #|\n|^(true|false|null|yes|no|on|off|~)$|^[-+.]?\d/i.test(s))return JSON.stringify(s);
    return s;
  }
  function yamlValue(v){
    if(Array.isArray(v))return v.length?null:'[]';
    if(v&&typeof v==='object')return Object.keys(v).length?null:'{}';
    return yamlScalar(v);
  }
  function yamlLines(v,pad){
    var lines=[],list=Array.isArray(v);
    function put(head,x){
      var flat=yamlValue(x);
      if(flat!==null){lines.push(head+(list?'':' ')+flat);return;}
      if(list&&!Array.isArray(x)){
        var sub=yamlLines(x,pad+'  ');sub[0]=head+sub[0].slice(pad.length+2);
        lines.push.apply(lines,sub);
      }else{lines.push(head.replace(/ $/,''));lines.push.apply(lines,yamlLines(x,pad+'  '));}
    }
    if(list)v.forEach(function(x){put(pad+'- ',x);});
    else Object.keys(v).forEach(function(k){put(pad+(/^[^\s\-?:,\[\]{}#&*!|>'"%@`][^:#\n]*$/.test(k)&&!/\s$/.test(k)?k:JSON.stringify(k))+':',v[k]);});
    return lines;
  }
  function toYaml(v){var flat=yamlValue(v);return (flat!==null?flat:yamlLines(v,'').join('\n')).replace(/\s+$/,'');}
  function substitudeMacros(text){
    var chat=null,global=null;
    return String(text).replace(/\{\{([^{}]*)\}\}/g,function(all,inner){
      var at=inner.indexOf('::'),name=(at<0?inner:inner.slice(0,at)).trim().toLowerCase(),arg=at<0?'':inner.slice(at+2);
      if(name==='user')return getCurrentPersonaName()||'';
      if(name==='char')return getCurrentCharacterName()||'';
      if(name==='lastmessageid')return String(getLastMessageId());
      if(name==='getvar'){
        if(!chat)chat=getVariables({type:'chat'});
        var c=chat[arg.trim()];return c===undefined?'':typeof c==='object'?JSON.stringify(c):String(c);
      }
      if(name==='getglobalvar'){
        if(!global)global=getVariables({type:'global'});
        var g=global[arg.trim()];return g===undefined?'':typeof g==='object'?JSON.stringify(g):String(g);
      }
      if(name==='get_message_variable'||name==='format_message_variable'){
        var v=dig(displayFloor===null?messageVariables():getVariables({type:'message',message_id:displayFloor}),macroPath(arg));
        if(v===undefined)return all;
        if(name==='format_message_variable')return toYaml(noDollar(v));
        if(typeof v==='string')return v;
        return v===null?'null':JSON.stringify(v);
      }
      return all;
    });
  }


  // formatAsTavernRegexedString(text, source, destination, {depth}): the
  // regexes in play for this chat, as the engine last told this page, the
  // way ST runs them for display or for the prompt.
  var placements={user_input:1,ai_output:2,slash_command:3,world_info:5,reasoning:6};
  var regexPlans=new WeakMap();
  function regexFrom(s){
    var m=/^\/([\s\S]+)\/([dgimsuvy]*)$/.exec(String(s));
    try{return m?new RegExp(m[1],m[2]):new RegExp(String(s));}catch(e){return null;}
  }
  function trimmed(s,trims){
    [].concat(trims||[]).forEach(function(t){if(t)s=s.split(substitudeMacros(t)).join('');});
    return s;
  }
  function formatAsTavernRegexedString(text,source,destination,o){
    var place=placements[source],depth=o&&typeof o.depth==='number'?o.depth:null,out=String(text);
    if(!place)throw new TypeError('source is one of '+Object.keys(placements).join(', '));
    if(destination!=='display'&&destination!=='prompt')throw new TypeError('destination is display or prompt');
    displayRules().forEach(function(rule){
      var x=rule.raw||{},pl=[].concat(x.placement||[]),legacy=pl.indexOf(0)>=0;
      if(!rule.effective||(!legacy&&pl.indexOf(place)<0))return;
      if(!legacy&&(destination==='display'?!x.markdownOnly:!x.promptOnly))return;
      if(depth!==null&&((typeof x.minDepth==='number'&&x.minDepth>=-1&&depth<x.minDepth)||
        (typeof x.maxDepth==='number'&&x.maxDepth>=0&&depth>x.maxDepth)))return;
      var pattern=x.substituteRegex?substitudeMacros(x.findRegex||''):x.findRegex||'';
      var plan=regexPlans.get(rule);
      if(!plan){plan={};regexPlans.set(rule,plan);}
      if(plan.pattern!==pattern){plan.pattern=pattern;plan.find=regexFrom(pattern);}
      if(!plan.find)return;
      // Sticky matches keep lastIndex, even without the global flag.
      plan.find.lastIndex=0;
      out=out.replace(plan.find,function(){
        if(plan.template===undefined||plan.source!==x.replaceString){
          plan.source=x.replaceString;
          plan.template=String(x.replaceString||'').replace(/\{\{match\}\}/gi,'$0');
          plan.hasReferences=/\$\d+|\$<[^>]+>/.test(plan.template);
          plan.hasMacros=plan.template.indexOf('{{')>=0;
        }
        if(!plan.hasReferences)return plan.hasMacros?substitudeMacros(plan.template):plan.template;
        var args=[].slice.call(arguments),groups=typeof args[args.length-1]==='object'?args[args.length-1]:{};
        return substitudeMacros(plan.template.replace(/\$(\d+)|\$<([^>]+)>/g,function(all,n,name){
          var m=n!==undefined?args[+n]:(groups||{})[name];
          return m?trimmed(String(m),x.trimStrings):'';
        }));
      });
    });
    return out;
  }
  var displayFloor=null;
  function displayError(message){
    var e=new Error(message);e.code='unsupportedCapability';e.committed=false;return e;
  }
  // Text, Markdown and simple presentation tags are generated from a fixed
  // vocabulary. Rich HTML requires the browser's native sanitizing parser.
  function displayedHtml(source){
    var raw=false;
    function escape(t){return t.replace(/[&<>"]/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c];});}
    function textHtml(t){
      return escape(t).replace(/&amp;(?=(?:amp|lt|gt|quot|apos|nbsp|#(?:[0-9]+|x[0-9a-f]+));)/gi,'&');
    }
    function words(t){
      return textHtml(t).replace(/\*\*(?!\s)([^*\n]*?[^*\s])\*\*/g,'<strong>$1</strong>')
        .replace(/(^|[^*\w])\*(?![\s*])([^*\n]*?[^*\s])\*(?![*\w])/g,'$1<em>$2</em>')
        .replace(/(^|[^\w])_(?![\s_])([^_\n]*?[^_\s])_(?!\w)/g,'$1<em>$2</em>')
        .replace(/“[^”\n]*”|「[^」\n]*」|『[^』\n]*』|«[^»\n]*»|＂[^＂\n]*＂|&quot;(?:(?!&quot;)[^\n])*&quot;/g,'<q>$&</q>');
    }
    var markup=/`([^`\n]+)`|<(?:\/?[a-z][\w:.-]*|!--|!doctype)(?:[^<>"']|"[^"]*"|'[^']*')*>/gi;
    var htmlToken=/<!--[\s\S]*?(?:-->|$)|<(?:\/?[a-z][\w:.-]*|!--|!doctype)(?:[^<>"']|"[^"]*"|'[^']*')*>/gi;
    var basic=/^<(\/?)(span|div|p|br|hr|b|strong|i|em|u|s|del|ins|sub|sup|q|code|pre|kbd|mark|small|blockquote|h[1-6]|ul|ol|li|table|thead|tbody|tfoot|tr|th|td|caption|details|summary|section|article)([ \t]*)(\/?)>$/i;
    function basicTag(text){
      var m=basic.exec(text);
      if(m&&(!m[4]||(!m[1]&&/^(?:br|hr)$/i.test(m[2]))))return '<'+m[1]+m[2].toLowerCase()+'>';
      return null;
    }
    function inline(t,htmlBlock){
      var pos=0,out='';
      var text=htmlBlock?textHtml:words;
      var token=htmlBlock?htmlToken:markup,m;
      token.lastIndex=0;
      while((m=token.exec(t))!==null){
        out+=text(t.slice(pos,m.index));
        if(m[1]!==undefined)out+='<code>'+escape(m[1])+'</code>';
        else {
          var plain=basicTag(m[0]);
          if(plain===null){
            raw=true;
            // Rich block HTML is parsed as a complete fragment by setHTML.
            if(htmlBlock)return t;
            plain=m[0];
          }
          out+=plain;
        }
        pos=m.index+m[0].length;
      }
      return out+text(t.slice(pos));
    }
    var out=[];
    var block=/^<(div|p|style|script|table|details|section|article|center|ul|ol|blockquote|pre|h[1-6]|hr|img|svg|iframe|form|figure|dsh-[\w-]+)\b/i;
    function paragraph(chunk){
      var t=chunk.trim();if(!t)return;
      if(block.test(t)){out.push(inline(t,true));return;}
      var h=/^(#{1,6})\s+([^\n]*)$/.exec(t);
      if(h){var n=h[1].length;out.push('<h'+n+'>'+inline(h[2])+'</h'+n+'>');}
      else if(t.split('\n').every(function(l){return /^\s*>/.test(l);}))out.push('<blockquote><p>'+inline(t.replace(/^\s*>[ \t]*/gm,'')).replace(/\n/g,'<br>')+'</p></blockquote>');
      else out.push('<p>'+inline(t).replace(/\n/g,'<br>')+'</p>');
    }
    var s=source.replace(/\r\n/g,'\n'),at=0,firstAt=0,first=true,root='',depth=0;
    // Scan original offsets. A quoted attribute, comment or raw-text element
    // can contain both blank lines and strings that look like the root tag.
    var marks=/\n[ \t]*\n|<!--[\s\S]*?(?:-->|$)|<(\/?)([a-z][\w:.-]*)(?:[^<>"']|"[^"]*"|'[^']*')*>/gi;
    var rawClose={script:/<\/script\s*>/gi,style:/<\/style\s*>/gi,textarea:/<\/textarea\s*>/gi,title:/<\/title\s*>/gi,iframe:/<\/iframe\s*>/gi};
    var fence=/^[ ]{0,3}(([`~])\2{2,}(?!\2))([^\n`]*)\n([\s\S]*?)\n?^[ ]{0,3}\1\2*[ \t]*$/gm;
    var f=fence.exec(s),mark=marks.exec(s);
    while(mark||f){
      if(!depth&&f&&(!mark||f.index<=mark.index)){
        paragraph(s.slice(at,f.index));
        var lang=/^[\w-]*/.exec(f[3].trim())[0].toLowerCase();
        out.push('<pre><code'+(lang?' class="language-'+lang+'"':'')+'>'+escape(f[4])+'</code></pre>');
        firstAt=at=marks.lastIndex=fence.lastIndex;first=true;
        f=fence.exec(s);mark=marks.exec(s);continue;
      }
      if(!mark)break;
      if(mark[0].charAt(0)==='\n'){
        if(!depth){paragraph(s.slice(at,mark.index));firstAt=at=marks.lastIndex;first=true;}
      }else{
        var name=(mark[2]||'').toLowerCase(),closing=!!mark[1];
        if(first){
          first=false;
          if(!closing&&block.test(mark[0])&&!s.slice(firstAt,mark.index).trim()&&name!=='hr'&&name!=='img')root=name;
        }
        if(root&&name===root){
          if(closing)depth--;else if(name!=='svg'||!(/\/>$/.test(mark[0])))depth++;
          if(!depth){root='';firstAt=marks.lastIndex;first=true;}
        }
        var close=!closing&&Object.prototype.hasOwnProperty.call(rawClose,name)?rawClose[name]:null;
        if(depth&&close){
          close.lastIndex=marks.lastIndex;
          var end=close.exec(s);
          marks.lastIndex=end?close.lastIndex:s.length;
          if(end&&name===root){depth=0;root='';firstAt=marks.lastIndex;first=true;}
        }
      }
      if(!depth&&f&&f.index<marks.lastIndex){fence.lastIndex=marks.lastIndex;f=fence.exec(s);}
      mark=marks.exec(s);
    }
    if(depth)s.slice(at).split(/\n[ \t]*\n/).forEach(paragraph);else paragraph(s.slice(at));
    var html=out.join('\n');if(!raw)return html;
    var box=document.createElement('div');
    if(typeof box.setHTML!=='function')throw displayError('Raw HTML formatting requires the native HTML sanitizer in this WebView.');
    box.setHTML(html);return box.innerHTML;
  }
  function formatAsDisplayedMessage(text,o){
    var last=getLastMessageId(),id=o&&o.message_id!==undefined?o.message_id:'last';
    if(id==='last')id=last;
    else if(id==='last_user'||id==='last_char')id=lastDisplayRole(id==='last_user'?'user':'assistant');
    else if(Number.isInteger(id)&&id<0)id=last+1+id;
    if(!Number.isInteger(id)||id<0||id>last)throw new RangeError('No such display floor: '+id);
    var m=displayMessage(id);
    if(!m)throw displayError('This island only reads its own, first and latest floors.');
    var previous=displayFloor;displayFloor=id;
    try{
      var expanded=substitudeMacros(text);
      var filtered=formatAsTavernRegexedString(expanded,m.role==='user'?'user_input':'ai_output','display',{depth:last-id});
      return displayedHtml(filtered);
    }finally{displayFloor=previous;}
  }

''';
