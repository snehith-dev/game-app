import SwiftUI
import WebKit

struct ArticleReader: UIViewRepresentable {
    @ObservedObject private var accent = AccentColorManager.shared
    let story: GamingStory
    let usePublisherPage: Bool
    @Binding var loading: Bool
    @Binding var failed: Bool
    @Binding var video: ArticleVideo?

    static var appOrigin: URL {
        URL(string: "https://" + (Bundle.main.bundleIdentifier ?? "gamesync") + "/")!
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.underPageBackgroundColor = .systemBackground
        web.navigationDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        if usePublisherPage {
            web.load(URLRequest(url: story.link))
        } else {
            let color = linkColor(context.environment)
            context.coordinator.color = color
            web.loadHTMLString(Self.document(story, linkColor: color), baseURL: Self.appOrigin)
        }
        return web
    }

    private func linkColor(_ environment: EnvironmentValues) -> String {
        let color = accent.currentAccentColor.resolve(in: environment)
        func byte(_ component: Float) -> Int {
            Int((max(0, min(1, component)) * 255).rounded())
        }
        return String(format: "#%02X%02X%02X", byte(color.red), byte(color.green), byte(color.blue))
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        let color = linkColor(context.environment)
        guard context.coordinator.color != color else { return }
        context.coordinator.color = color
        context.coordinator.applyAccent(web)
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.lookup?.cancel()
        coordinator.comments?.cancel()
        coordinator.widget?.stop()
        web.navigationDelegate = nil
        web.pauseAllMediaPlayback()
        web.stopLoading()
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var color = ""
        func applyAccent(_ web: WKWebView) {
            guard !color.isEmpty else { return }
            web.callAsyncJavaScript("document.documentElement.style.setProperty('--app-accent', color)",
                                    arguments: ["color":color], in: nil, in: .page, completionHandler: nil)
        }
        let reader: ArticleReader
        var lookup: Task<Void, Never>?
        var widget: PublisherDiscussion?
        var comments: Task<Void, Never>?
        init(_ reader: ArticleReader) { self.reader = reader }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            applyAccent(webView)
            reader.loading = false
            guard !reader.usePublisherPage else { return }
            resolve(webView)
            if webView.url?.host == ArticleReader.appOrigin.host || webView.url?.scheme == "about" {
                loadComments(webView)
            }
        }

        private func loadComments(_ web: WKWebView) {
            comments?.cancel()
            let story = reader.story
            widget?.stop()
            widget = nil
            comments = Task { @MainActor [weak self, weak web] in
                var result = try? await ArticleComments.load(story)
                var append = false
                while !Task.isCancelled, let web {
                    let args: [String: Any] = ["page": result?.page ?? "", "forum": result?.forum ?? "",
                        "append": append, "failed": result == nil, "pending": result?.next != nil]
                    let count: Int? = await withCheckedContinuation { continuation in
                        web.callAsyncJavaScript(
                        "return window.showDiscussion?.(page,forum,append,failed,pending)",
                        arguments: args, in: nil, in: .page) { result in
                            continuation.resume(returning: (try? result.get()) as? Int)
                        }
                    }
                    guard !Task.isCancelled else { return }
                    if !append, count == 0, story.source != .steam, story.source != .community {
                        let widget = PublisherDiscussion()
                        self?.widget = widget
                        await widget.display(story.link, in: web)
                        return
                    }
                    guard let next = result?.next else { return }
                    append = true
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled else { return }
                    result = try? await ArticleComments.steamPage(next)
                }
            }
        }

        private func resolve(_ web: WKWebView) {
            guard lookup == nil else { return }
            lookup = Task { @MainActor [weak self, weak web] in
                defer { self?.lookup = nil }
                let script = "Array.from(document.querySelectorAll('[data-clip]'), e => e.dataset.clip)"
                guard let slugs = try? await web?.evaluateJavaScript(script) as? [String],
                      !slugs.isEmpty else { return }
                let videos = await IGNChannel.shared.videos()
                for slug in Set(slugs) {
                    guard !Task.isCancelled else { return }
                    let video = videos[slug]
                    let stream = video == nil ? await IGNVideo.publishedMedia(slug) : nil
                    guard !Task.isCancelled else { return }
                    web?.callAsyncJavaScript("window.resolveClip?.(slug,video,stream)",
                        arguments: ["slug":slug, "video":video ?? "", "stream":stream ?? ""],
                        in: nil, in: .page, completionHandler: nil)
                }
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { fail() }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { fail() }
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
                fail()
                decisionHandler(.cancel)
            } else { decisionHandler(.allow) }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url else { decisionHandler(.cancel); return }
            if url.scheme == "gamesync-comments" {
                decisionHandler(.cancel)
                if action.sourceFrame.isMainFrame && action.navigationType == .linkActivated &&
                    (webView.url?.host == ArticleReader.appOrigin.host || webView.url?.scheme == "about") {
                    loadComments(webView)
                }
                return
            }
            if url.scheme == "gamesync-player" {
                decisionHandler(.cancel)
                let id = url.lastPathComponent
                guard !reader.usePublisherPage, action.sourceFrame.isMainFrame,
                      action.navigationType == .linkActivated, url.host == "youtube",
                      id.wholeMatch(of: /[A-Za-z0-9_-]{11}/) != nil else { return }
                webView.pauseAllMediaPlayback()
                reader.video = ArticleVideo(id: id)
                return
            }
            if url.scheme == "gamesync-retry", action.sourceFrame.isMainFrame, !reader.usePublisherPage {
                decisionHandler(.cancel)
                resolve(webView)
                return
            }
            let host = url.host?.lowercased() ?? ""
            let ignVideo = (host == "ign.com" || host.hasSuffix(".ign.com")) &&
                (url.pathComponents.contains("videos") || url.pathComponents.contains("video"))
            if action.targetFrame == nil || (action.targetFrame?.isMainFrame == true &&
                (ignVideo || !action.sourceFrame.isMainFrame)) {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(["https", "about", "blob"].contains(url.scheme ?? "") ? .allow : .cancel)
        }

        private func fail() {
            reader.loading = false
            reader.failed = true
        }
    }

    // Only the trusted template runs scripts. Rebuild feed markup from approved elements.
    static func document(_ story: GamingStory, linkColor: String) -> String {
        let known = String(decoding: (try? JSONEncoder().encode(IGNVideo.known)) ?? Data(), as: UTF8.self)
        let fields = [story.title, story.articleHTML ?? "", story.image?.absoluteString ?? "", story.link.absoluteString, known, story.summary, story.source == .pc ? "viafoura-comments" : "comments"]
        let payload = (try? JSONEncoder().encode(fields))?.base64EncodedString() ?? ""
        return #"""
        <!doctype html><html><head>
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src https:; media-src https:; frame-src https://www.youtube.com https://www.youtube-nocookie.com https://player.vimeo.com">
        <style>
        :root{color-scheme:light dark;--app-accent:\#(linkColor)}body{font:-apple-system-body;font-size:18px;line-height:1.48;margin:18px auto 40px;padding:0 18px;max-width:720px;overflow-wrap:anywhere}
        h1{font-size:1.38em;letter-spacing:-.55px;line-height:1.2}h2,h3{line-height:1.25}
        a{color:var(--app-accent);text-decoration:none}img,video,iframe{display:block;width:100%;height:auto;border:0;border-radius:16px;margin:14px auto}
        .clip{display:grid;place-items:center;position:relative;background:#16171a center/cover;aspect-ratio:16/9;margin:14px auto;border-radius:16px;overflow:hidden}
        .wide{display:block;width:fit-content;margin:-6px 0 14px auto;font-size:15px;padding:6px 0}
        .clip:has(iframe){min-height:200px}
        .clip video{margin:0;max-height:100%;object-fit:contain}.clip iframe{position:absolute;inset:0;height:100%;margin:0}
        .clip button,.clip span{border:0;font:inherit;background:#111d;color:white;border-radius:22px;padding:11px 18px;font-weight:600}
        .retry{width:100%;aspect-ratio:16/9;border:0;border-radius:16px;background:#18191c;color:white;font:inherit}
        iframe{aspect-ratio:16/9;background:#111}figure{margin:0}figcaption{font-size:.82em;opacity:.7}blockquote{margin:1em 0;padding-left:14px;border-left:3px solid #8886}
        main.folded{max-height:460px;overflow:hidden;mask-image:linear-gradient(black 89%,transparent)}
        #expand,#full,#more{color:var(--app-accent);background:none;border:none;padding:10px 0;font:inherit;cursor:pointer}
        #discussion{border-top:1px solid #8885;margin-top:20px;font-size:16px}
        #discussion h2{font-size:20px;margin:16px 0}
        .reply{display:flex;gap:12px;border-bottom:1px solid #8884;padding:14px 0}
        .reply p{margin:4px 0;white-space:pre-wrap}
        .avatar{flex:none;width:36px;height:36px;border-radius:50%;display:grid;place-items:center;background:color-mix(in srgb,var(--app-accent) 16%,transparent);color:var(--app-accent);font-weight:bold}
        #status{opacity:.74}
        </style></head><body><h1></h1><main id="article"></main>
        <button id="expand" aria-controls="article" aria-expanded="false" hidden>Show more</button>
        <a id="full" hidden>Show more</a>
        <section id="discussion"><h2>Comments</h2><div id="status" role="status">Loading comments…</div>
        <div id="replies"></div><button id="more" hidden>Show more comments</button>
        <a id="again" href="gamesync-comments://retry" hidden>Retry</a>
        <div id="widget"></div></section>
        <script>
        const [title,html,cover,base,known,summary,anchor]=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob("\#(payload)"),c=>c.charCodeAt(0))));
        document.querySelector('h1').textContent=title;
        const root=document.querySelector('main'), seen=new Set();
        const safe=s=>{try{if(s){let u=new URL(s,base);if(u.protocol==='https:')return u.href}}catch{}return ''};
        function add(parent,tag){const el=document.createElement(tag);parent.append(el);return el}
        function photo(parent,url){
          if(!url||seen.has(url.split('?')[0]))return;
          seen.add(url.split('?')[0]);
          const el=add(parent,'img');el.loading='lazy';el.onerror=()=>el.remove();el.src=url
        }
        function player(parent,src,label){
          if(seen.has(src))return true;
          seen.add(src);
          const el=add(parent,'iframe');
          el.title=label;el.loading='lazy';el.allowFullscreen=true;
          el.allow='fullscreen; encrypted-media; picture-in-picture; autoplay';
          el.referrerPolicy='strict-origin-when-cross-origin';
          el.onerror=()=>window.playerUnavailable(src);
          el.src=src;
          return true
        }
        window.playerUnavailable=src=>{
          for(const el of root.querySelectorAll('iframe')){
            if(el.src!==src)continue;
            const retry=document.createElement('button');
            retry.className='retry';retry.textContent='Video unavailable · Tap to retry';
            retry.onclick=()=>{retry.replaceWith(el);el.src=src};
            el.replaceWith(retry)
          }
        };
        const uploads=JSON.parse(known);
        function retry(box,action){
          box.replaceChildren();
          const button=add(box,'button');button.textContent='Video unavailable · Retry';
          button.onclick=action
        }
        function youtube(box,id){
          if(!/^[a-zA-Z0-9_-]{11}$/.test(id))return false;
          box.replaceChildren();
          const frame=add(box,'iframe');
          frame.title='YouTube video';
          frame.allowFullscreen=true;
          frame.allow='fullscreen; encrypted-media; picture-in-picture; autoplay';
          frame.referrerPolicy='strict-origin-when-cross-origin';
          frame.src='https://www.youtube.com/embed/'+id+'?playsinline=1&controls=1';
          const wide=document.createElement('a');
          wide.className='wide';wide.href='gamesync-player://youtube/'+id;
          wide.textContent='⛶  Full screen';
          box.after(wide);
          return true
        }
        function ignPlayer(parent,slug){
          if(!/^[a-z0-9_-]+$/i.test(slug))return false;
          if(seen.has(slug))return true;
          seen.add(slug);
          const box=add(parent,'div');box.className='clip';
          if(Object.hasOwn(uploads,slug))youtube(box,uploads[slug]);
          else{
            box.dataset.clip=slug;
            if(safe(cover))box.style.backgroundImage='url("'+safe(cover)+'")';
            add(box,'span').textContent='Finding video…'
          }
          return true
        }
        window.resolveClip=(slug,id,stream)=>{
          for(const box of root.querySelectorAll('[data-clip]')){
            if(box.dataset.clip!==slug)continue;
            if(/^[\w-]{11}$/.test(id)){delete box.dataset.clip;youtube(box,id);continue}
            box.replaceChildren();
            if(stream && embed(box,safe(stream))){
              const media=box.querySelector('video,iframe');
              if(media){
                media.addEventListener('error',()=>{seen.delete(stream);retry(box,()=>location.href='gamesync-retry://video')});
                continue
              }
            }
            retry(box,()=>{
              if(stream)seen.delete(stream);
              location.href='gamesync-retry://video'
            })
          }
        };
        function embed(parent,src){
          if(!src)return false;
          const url=new URL(src), host=url.hostname.replace(/^www[.]/,'');
          let id=url.pathname.split('/').filter(Boolean).pop();
          if((host==='ign.com'||host.endsWith('.ign.com')) && /\/videos?\//i.test(url.pathname))return ignPlayer(parent,id);
          if(host==='widgets.ign.com'){
            const page=safe(url.searchParams.get('url'));
            return !!page && ignPlayer(parent,new URL(page).pathname.split('/').filter(Boolean).pop())
          }
          if(['youtube.com','m.youtube.com','youtube-nocookie.com','youtu.be'].includes(host)){
            id=url.searchParams.get('v')||id;
            if(!/^[\w-]{11}$/.test(id))return false;
            const box=parent.classList?.contains('clip')?parent:add(parent,'div');
            box.className='clip';
            return youtube(box,id)
          }
          if(host==='vimeo.com' && /^\d+$/.test(id))src='https://player.vimeo.com/video/'+id;
          if(host==='player.vimeo.com'||src.startsWith('https://player.vimeo.com/video/'))return player(parent,src,'Vimeo video');
          if(/\.(mp4|m4v|m3u8|webm)$/i.test(url.pathname)){
            if(!seen.has(src)){
              seen.add(src);
              const video=add(parent,'video');video.controls=true;video.playsInline=true;video.preload='metadata';video.src=src
            }
            return true
          }
          return false
        }
        function render(node,parent){
          if(node.nodeType===3){parent.append(document.createTextNode(node.textContent));return}
          if(node.nodeType!==1)return;
          const tag=node.localName;
          if(['script','style','noscript','form','nav','aside','button','svg','object','template','h1'].includes(tag))return;
          const src=safe(node.dataset.lazySrc||node.dataset.src||node.getAttribute('src'));
          if(tag==='img'){photo(parent,src);return}
          if(tag==='iframe'){embed(parent,src);return}
          if(node.classList.contains('wp-block-embed__wrapper') && !node.querySelector('iframe')
             && embed(parent,safe(node.textContent.trim())))return;
          if(node.dataset.transform==='ignvideo' && ignPlayer(parent,node.dataset.slug||''))return;
          if(tag==='a' && embed(parent,safe(node.getAttribute('href'))))return;
          if(tag==='video'){
            const video=add(parent,'video');video.controls=true;video.playsInline=true;video.preload='metadata';
            const poster=safe(node.getAttribute('poster'));if(poster)video.poster=poster;
            if(src)video.src=src;
            for(const child of node.querySelectorAll('source')){
              const url=safe(child.getAttribute('src'));if(url)add(video,'source').src=url
            }
            return
          }
          let out=parent;
          if(['p','h2','h3','h4','strong','b','i','em','ul','ol','li','br','blockquote','figure','figcaption','div','code','hr'].includes(tag))out=add(parent,tag);
          if(tag==='a'){
            const href=safe(node.getAttribute('href'));if(href&&!node.querySelector('[data-transform=ignvideo],iframe,video')){out=add(parent,'a');out.href=href}
          }
          for(const child of node.childNodes)render(child,out)
        }
        const fragment=document.createElement('template');
        fragment.innerHTML=html;
        const hero=safe(cover);
        const hasHero=hero&&Array.from(fragment.content.querySelectorAll('img')).some(img=>
          safe(img.dataset.lazySrc||img.dataset.src||img.getAttribute('src')).split('?')[0]===hero.split('?')[0]);
        const standalone=embed(root,base);
        if(!standalone && hero&&!hasHero)photo(root,hero);
        for(const child of fragment.content.childNodes)render(child,root);
        const byID=id=>document.getElementById(id);
        const expand=byID('expand'),full=byID('full'),replies=byID('replies'),more=byID('more');
        const statusLine=byID('status'),again=byID('again');
        const needsBody=!standalone && (!html.trim() || (html.length<450 && !root.querySelector('video,iframe,.clip')));
        if(!html.trim() && summary)add(root,'p').textContent=summary;
        if(needsBody){full.href=base;full.hidden=false}
        let expanded=false;
        function measure(){
          if(expanded)return;
          const long=root.scrollHeight>485;
          root.classList.toggle('folded',long);
          expand.hidden=!long;
          if(long)full.hidden=true
        }
        expand.onclick=()=>{
          expanded=!expanded;
          root.classList.toggle('folded',!expanded);
          expand.textContent=expanded?'Show less':'Show more';
          expand.setAttribute('aria-expanded',String(expanded));
          if(!expanded)expand.scrollIntoView({block:'center'})
        };
        measure();
        root.addEventListener('load',measure,true);
        new ResizeObserver(measure).observe(root);
        again.onclick=()=>{again.hidden=true;statusLine.textContent='Loading comments…'};
        const rows=[],keys=new Set();
        let index=0;
        window.showDiscussion=(page,forum,append,failed,pending=false)=>{
          if(!append){
            rows.length=0;keys.clear();index=0;replies.replaceChildren();more.hidden=true;
            byID('widget').style.height='0px'
          }
          again.hidden=!failed;
          if(failed){statusLine.textContent=append?'Couldn’t load remaining replies.':'Comments couldn’t be loaded here.';return rows.length}
          // Parse a detached template. Never mount publisher scripts or comment HTML.
          const doc=document.createElement('template');
          doc.innerHTML=forum||page;
          const tree=doc.content;
          if(needsBody && page){
            const article=tree.querySelector('#article-body,.entry-content,[itemprop="articleBody"],.article-content');
            if(article && article.textContent.trim().length>root.textContent.trim().length){
              root.replaceChildren();
              for(const child of article.childNodes)render(child,root);
              full.hidden=true;measure()
            }
          }
          function record(name,body,id){
            const text=(body||'').trim();
            if(!text||keys.has(id||name+'|'+text))return;
            keys.add(id||name+'|'+text);
            rows.push({name:(name||'Reader').trim()||'Reader',text})
          }
          for(const item of tree.querySelectorAll('.commentthread_comment,.comment-body,[itemtype$="/Comment"]')){
            const author=item.querySelector('.commentthread_author_link,.comment-author .fn,[itemprop="author"]');
            const message=item.querySelector('.commentthread_comment_text,.comment-content,[itemprop="text"]');
            if(!message)continue;
            for(const br of message.querySelectorAll('br'))br.replaceWith('\n');
            record(author?.textContent,message.textContent,item.id)
          }
          for(const script of tree.querySelectorAll('script[type="application/ld+json"]')){
            try{
              const data=JSON.parse(script.textContent);
              for(const obj of [].concat(data?.['@graph']||data)){
                for(const c of [].concat(obj?.comment||[])){
                  if(typeof c?.text==='string')record(typeof c.author==='string'?c.author:c.author?.name,c.text)
                }
              }
            }catch{}
          }
          statusLine.textContent=pending?'Loading more comments…':(rows.length?'':'No public replies found.');
          function batch(){
            for(const {name,text} of rows.slice(index,index+10)){
              const row=add(replies,'div');row.className='reply';
              const avatar=add(row,'span');avatar.className='avatar';avatar.textContent=Array.from(name)[0].toUpperCase();
              const body=add(row,'div');add(body,'strong').textContent=name;add(body,'p').textContent=text
            }
            index=Math.min(index+10,rows.length);more.hidden=index>=rows.length
          }
          more.onclick=batch;
          if(!append || !index)batch();else more.hidden=index>=rows.length;
          return rows.length
        };
        </script></body></html>
        """#
    }
}

struct ArticleVideo: Identifiable {
    let id: String
}

// Use a separate top-level embed so the reader keeps its current scroll position.
struct ArticleVideoPlayer: UIViewRepresentable {
    let clip: ArticleVideo

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        let endpoint = URL(string: "https://www.youtube.com/embed/\(clip.id)?playsinline=1&controls=1")!
        var request = URLRequest(url: endpoint)
        request.setValue(ArticleReader.appOrigin.absoluteString, forHTTPHeaderField: "Referer")
        web.load(request)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.targetFrame?.isMainFrame == true {
                guard let url = action.request.url, url.scheme == "https",
                      url.host == "www.youtube.com", url.path.hasPrefix("/embed/") else {
                    decisionHandler(.cancel)
                    return
                }
            }
            decisionHandler(.allow)
        }
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.navigationDelegate = nil
        web.pauseAllMediaPlayback()
        web.stopLoading()
    }
}
