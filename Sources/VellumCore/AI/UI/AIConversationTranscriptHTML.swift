enum AIConversationTranscriptHTML {
    static let document = #"""
    <!doctype html>
    <html>
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <style>
        :root { color-scheme: dark; }
        html, body {
          margin: 0;
          padding: 0;
          background: transparent;
          color: \#(VellumColors.cssHex(VellumColors.foreground));
          font: 13px -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
          line-height: 1.55;
          overflow-y: auto;
          scrollbar-width: none;
        }
        html::-webkit-scrollbar,
        body::-webkit-scrollbar,
        *::-webkit-scrollbar {
          width: 0;
          height: 0;
          display: none;
        }
        body { box-sizing: border-box; }
        #content {
          padding: 14px;
          box-sizing: border-box;
        }
        .messages {
          display: flex;
          flex-direction: column;
          gap: 14px;
        }
        .row {
          display: flex;
          width: 100%;
          box-sizing: border-box;
        }
        .row.user {
          justify-content: flex-end;
        }
        .row.assistant,
        .row.error {
          justify-content: flex-start;
        }
        .user-bubble {
          max-width: calc(100% - 68px);
          box-sizing: border-box;
          padding: 9px 12px;
          border-radius: 6px;
          background: \#(VellumColors.cssHex(VellumColors.selection));
          color: \#(VellumColors.cssHex(VellumColors.foreground));
          white-space: pre-wrap;
          overflow-wrap: anywhere;
        }
        .assistant-markdown {
          width: 100%;
          box-sizing: border-box;
          color: \#(VellumColors.cssHex(VellumColors.foreground));
          overflow-wrap: anywhere;
        }
        .assistant-markdown > :first-child { margin-top: 0; }
        .assistant-markdown > :last-child { margin-bottom: 0; }
        .thinking {
          color: \#(VellumColors.cssHex(VellumColors.muted));
          font-style: italic;
          margin: 0;
        }
        h1, h2, h3 {
          color: \#(VellumColors.cssHex(VellumColors.foreground));
          margin: 0.8em 0 0.35em;
          line-height: 1.25;
          font-weight: 650;
        }
        h1 { font-size: 16px; }
        h2 { font-size: 15px; }
        h3 { font-size: 14px; }
        p { margin: 0 0 0.72em; }
        ul, ol {
          margin: 0 0 0.82em 1.25em;
          padding: 0;
        }
        li { margin: 0.18em 0; }
        blockquote {
          margin: 0.7em 0;
          padding: 0.2em 0 0.2em 0.8em;
          border-left: 2px solid \#(VellumColors.cssHex(VellumColors.blue));
          color: \#(VellumColors.cssHex(VellumColors.muted));
        }
        code {
          background: \#(VellumColors.cssHex(VellumColors.background));
          color: \#(VellumColors.cssHex(VellumColors.foreground));
          padding: 1px 4px;
          border-radius: 4px;
          font-family: "SF Mono", Menlo, monospace;
          font-size: 12px;
        }
        pre {
          background: \#(VellumColors.cssHex(VellumColors.background));
          border: 1px solid \#(VellumColors.cssHex(VellumColors.border));
          border-radius: 7px;
          padding: 10px;
          overflow-x: auto;
          scrollbar-width: none;
        }
        pre code {
          background: transparent;
          padding: 0;
        }
        strong { color: \#(VellumColors.cssHex(VellumColors.foreground)); }
        em { color: \#(VellumColors.cssHex(VellumColors.foreground)); }
        a { color: \#(VellumColors.cssHex(VellumColors.blue)); }
        .math-display {
          margin: 0.85em 0;
          overflow-x: auto;
          scrollbar-width: none;
        }
        mjx-container {
          color: \#(VellumColors.cssHex(VellumColors.foreground));
        }
        .error-bubble {
          box-sizing: border-box;
          max-width: 100%;
          padding: 8px 11px;
          border: 1px solid \#(VellumColors.cssHex(ToastKind.error.color))61;
          border-radius: 7px;
          background: \#(VellumColors.cssHex(ToastKind.error.color))1C;
          color: \#(VellumColors.cssHex(ToastKind.error.color));
          white-space: pre-wrap;
          overflow-wrap: anywhere;
        }
      </style>
    </head>
    <body>
      <main id="content"><div class="messages"></div></main>
      <script>
        \#(AIMarkdownJavaScript.source)
        function renderMessage(message, thinkingText) {
          const role = message.role || 'assistant';
          const content = String(message.content || '');
          if (role === 'user') {
            return `<div class="row user"><div class="user-bubble">${escapeHTML(content).replace(/\n/g, '<br>')}</div></div>`;
          }
          const body = content.trim()
            ? renderMarkdown(content)
            : `<p class="thinking">${escapeHTML(thinkingText || 'Thinking...')}</p>`;
          return `<div class="row assistant"><div class="assistant-markdown">${body}</div></div>`;
        }
        let scrollTarget, scrollFrame;
        window.vellumSetConversation = function(payload, followBottom) {
          const content = document.getElementById('content');
          const thinkingText = payload.thinkingText || 'Thinking...';
          const follow = followBottom || isNearBottom();
          const offset = window.scrollY;
          let changed = content;
          if (typeof payload.lastAssistant === 'string') {
            const messages = content.querySelector('.messages');
            messages.lastElementChild.outerHTML = renderMessage({ role: 'assistant', content: payload.lastAssistant }, thinkingText);
            changed = messages.lastElementChild;
          } else {
            let html = payload.messages.map(message => renderMessage(message, thinkingText)).join('');
            if (payload.errorMessage) {
              html += `<div class="row error"><div class="error-bubble">${escapeHTML(payload.errorMessage)}</div></div>`;
            }
            content.innerHTML = `<div class="messages">${html}</div>`;
          }
          scrollTarget = { follow, offset, expected: window.scrollY };
          afterRender();
          typesetMarkdown(content, afterRender, changed);
        };
        function afterRender() {
          reportContentHeight();
          settleScrollPosition();
        }
        function maximumScroll() {
          return Math.max(0, Math.max(document.documentElement.scrollHeight, document.body.scrollHeight) - window.innerHeight);
        }
        function isNearBottom() {
          return maximumScroll() - window.scrollY <= 10;
        }
        window.vellumScrollConversationToBottom = function() {
          scrollTarget = { follow: true, expected: window.scrollY };
          settleScrollPosition();
        };
        function settleScrollPosition() {
          cancelAnimationFrame(scrollFrame);
          applyScrollTarget();
          if (scrollTarget) { scrollFrame = requestAnimationFrame(applyScrollTarget); }
        }
        function applyScrollTarget() {
          // A frame or MathJax may finish long after the reader moved. Only correct
          // the position if it's still where our last layout actually left it.
          if (!scrollTarget || window.scrollY !== scrollTarget.expected) {
            scrollTarget = null;
            return;
          }
          const maximum = maximumScroll();
          const bottom = maximum <= 8 ? 0 : maximum;
          window.scrollTo(0, scrollTarget.follow ? bottom : Math.min(scrollTarget.offset, maximum));
          scrollTarget.expected = window.scrollY;
        }
        function postVellumMessage(message) {
          if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.vellumConversation) {
            window.webkit.messageHandlers.vellumConversation.postMessage(message);
          }
        }
        function reportContentHeight() {
          const content = document.getElementById('content');
          const height = content ? content.getBoundingClientRect().height : 0;
          postVellumMessage({ command: 'contentHeight', height: Math.ceil(height) });
        }
        window.addEventListener('resize', reportContentHeight);
      </script>
    </body>
    </html>
    """#
}
