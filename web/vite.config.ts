import tailwindcss from "@tailwindcss/vite";
import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";

// `npm run dev` proxies the leader's API so the UI can be developed against a running node.
export default defineConfig({
  plugins: [react(), tailwindcss()],
  // speaker.html is the page that turns a phone or TV into a speaker; its script has to run in older TV browsers.
  build: { target: ["es2020", "chrome79", "safari14"], rollupOptions: { input: ["index.html", "speaker.html"] } },
  server: {
    proxy: {
      "/api": "http://localhost:8080",
      "/ws": { target: "ws://localhost:8080", ws: true },
    },
  },
});
