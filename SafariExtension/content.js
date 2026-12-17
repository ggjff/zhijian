// 知乎内容页右下角浮动「知简」按钮，点击跳知简打开当前页。
// 知乎是 SPA，站内跳转不刷新页面，所以要跟着 pathname
// 变化增删按钮，不能只在加载时判断一次。
(function () {
  var CONTENT = /^\/(question|answer|p|pin|people|zvideo|video)\//;

  function sync() {
    // 不按 pathname 短路：知乎重渲染把按钮清掉时，
    // 同一路径下也要能补回来。
    var existing = document.getElementById("zhijian-jump");
    if (!CONTENT.test(location.pathname)) {
      if (existing) existing.remove();
      return;
    }
    if (existing || !document.body) return;

    var btn = document.createElement("button");
    btn.id = "zhijian-jump";
    btn.textContent = "知简";
    btn.setAttribute("aria-label", "在知简中打开");
    btn.style.cssText = [
      "position:fixed",
      "right:16px",
      "bottom:96px",
      "z-index:2147483647",
      "width:52px",
      "height:52px",
      "border-radius:50%",
      "border:none",
      "background:#2f6fed",
      "color:#fff",
      "font-size:15px",
      "font-weight:600",
      "box-shadow:0 4px 16px rgba(0,0,0,.25)",
      "-webkit-tap-highlight-color:transparent"
    ].join(";");
    btn.addEventListener("click", function () {
      location.href =
        "zhijian://open?url=" + encodeURIComponent(location.href);
    });
    document.body.appendChild(btn);
  }

  sync();
  window.addEventListener("popstate", sync);
  setInterval(sync, 800);
})();
