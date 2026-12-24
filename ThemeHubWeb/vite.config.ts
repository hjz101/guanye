import { defineConfig } from "vite";
import { cloudflare } from "@cloudflare/vite-plugin";

export default defineConfig({
  plugins: [cloudflare()],
  environments: {
    guanye_theme_hub: {
      build: {
        minify: "esbuild",
      },
    },
  },
  build: {
    minify: "esbuild",
    sourcemap: false,
  },
});
