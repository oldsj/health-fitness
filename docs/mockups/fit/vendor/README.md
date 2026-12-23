# Browser builds

These are local classic scripts so the mock-ups also work when opened from disk. Both packages came from the npm registry. Each license is beside its build.

- `pixi.js@8.24.0` uses `dist/pixi.min.js` with the source map link removed.
- `three@0.180.0` uses `build/three.module.js` and its sibling `three.core.js`. The standalone bundle was made with `esbuild@0.25.4`, with bundling and minification enabled, in IIFE format with the global name `THREE`. The entry point re-exports the following symbols from `./three.module.js`.

```js
export {
  WebGLRenderer, Scene, OrthographicCamera, HemisphereLight, DirectionalLight,
  Shape, ExtrudeGeometry, Mesh, MeshStandardMaterial, Group, PlaneGeometry,
  ShadowMaterial, PCFSoftShadowMap, Color, Vector3, MathUtils, MeshBasicMaterial
} from "./three.module.js"
```
