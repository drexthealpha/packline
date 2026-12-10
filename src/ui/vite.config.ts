import path from "node:path"
import react from "@vitejs/plugin-react"
import tailwindcss from "@tailwindcss/vite"
import { defineConfig } from "vite"

// Built into ../web, which IRIS serves at /packline/. Relative paths and hash routes,
// so the files work from any folder and IRIS needs no rewrite rules.
export default defineConfig({
  base: "./",
  plugins: [react(), tailwindcss()],
  resolve: { alias: { "@": path.resolve(__dirname, "src") } },
  build: {
    outDir: "../web",
    emptyOutDir: true,
    chunkSizeWarningLimit: 2000,
    // One stylesheet, and plain dynamic imports with no preload helper: the offline file
    // (python3 -m packline board --html) inlines every chunk through an import map.
    cssCodeSplit: false,
    modulePreload: false,
  },
  server: {
    // npm run dev: the API comes from the running stack (./setup.sh).
    proxy: {
      "^/(board|lots|humidity|issues|suppliers|info)": {
        target: "http://localhost:52773/packline",
        changeOrigin: true,
        auth: "superuser:SYS",
      },
    },
  },
})
