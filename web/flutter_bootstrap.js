{{flutter_js}}
{{flutter_build_config}}

const loading = document.getElementById("sepia-loading");
window.addEventListener("flutter-first-frame", () => loading?.remove(), { once: true });

const config = {
  // Keep CanvasKit/Skwasm font fallback on the same origin. The matching
  // Noto emoji and symbol subsets live under web/fonts/fallback.
  fontFallbackBaseUrl: "fonts/fallback/",
};

function showStartupFailure(error) {
  if (!loading?.isConnected) return;
  console.error("Sépia could not start", error);
  document.getElementById("sepia-loading-message").textContent = "Não foi possível abrir o Sépia.";
  document.getElementById("sepia-reload").hidden = false;
}

document.getElementById("sepia-reload")?.addEventListener("click", () => window.location.reload());

_flutter.loader.load({
  config,
  onEntrypointLoaded: async (initializer) => {
    try {
      const runner = await initializer.initializeEngine(config);
      await runner.runApp();
    } catch (error) {
      showStartupFailure(error);
    }
  },
  serviceWorkerSettings: {
    serviceWorkerVersion: {{flutter_service_worker_version}},
  },
}).catch(showStartupFailure);
