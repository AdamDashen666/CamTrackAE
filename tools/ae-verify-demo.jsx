// CamTrack AE: verifies an imported demo take inside After Effects.
// Usage (ExtendScript): var COMP_NAME = "Demo_Landscape_..."; $.evalFile(new File(".../ae-verify-demo.jsx"));
// Run the take's _AE.jsx first. Returns JSON: minInside (plate luminance under every null, expect ~0.92)
// and maxBeside (14 px to the side, expect < 0.4). Probe layers are removed afterwards.
(function () {
  var comp = null;
  for (var i = 1; i <= app.project.numItems; i++) {
    var it = app.project.item(i);
    if (it instanceof CompItem && it.name === COMP_NAME) { comp = it; }
  }
  if (!comp) { return JSON.stringify({ ok: false, error: "comp not found: " + COMP_NAME }); }
  var plate = comp.layer("Plate");
  var nulls = [];
  for (var l = 1; l <= comp.numLayers; l++) {
    var layer = comp.layer(l);
    if (layer.nullLayer) { nulls.push(layer.name); }
  }
  var probes = [];
  for (var n = 0; n < nulls.length; n++) {
    var probe = comp.layers.addNull();
    probe.name = "VERIFY_" + nulls[n];
    probe.property("ADBE Transform Group").property("ADBE Position").expression =
      'var N = thisComp.layer("' + nulls[n] + '"); var P = thisComp.layer("Plate");' +
      'var c = N.toComp(N.anchorPoint);' +
      'var q = P.fromComp([c[0], c[1]]);' +
      'var s = P.sampleImage(q, [1.5, 1.5], true, time);' +
      'var d = P.sampleImage([q[0] + 14, q[1]], [1.5, 1.5], true, time);' +
      'var inside = (c[0] > 10 && c[1] > 10 && c[0] < thisComp.width - 24 && c[1] < thisComp.height - 10) ? 1 : 0;' +
      '[inside * 1000 + (0.299*s[0] + 0.587*s[1] + 0.114*s[2]) * 100, 0.299*d[0] + 0.587*d[1] + 0.114*d[2]];';
    probes.push(probe);
  }
  var out = { ok: true, comp: comp.name, width: comp.width, height: comp.height, frames: [], minInside: 999, maxBeside: 0, samples: 0 };
  var step = Math.max(1, Math.floor(comp.duration * comp.frameRate / 12));
  for (var f = 0; f < comp.duration * comp.frameRate; f += step) {
    var t = f / comp.frameRate;
    var row = { frame: f, values: [] };
    for (var p = 0; p < probes.length; p++) {
      var v = probes[p].property("ADBE Transform Group").property("ADBE Position").valueAtTime(t, false);
      if (v[0] >= 1000) {
        var lum = (v[0] - 1000) / 100;
        row.values.push([nulls[p], Math.round(lum * 1000) / 1000, Math.round(v[1] * 1000) / 1000]);
        out.minInside = Math.min(out.minInside, lum);
        out.maxBeside = Math.max(out.maxBeside, v[1]);
        out.samples += 1;
      }
    }
    out.frames.push(row);
  }
  for (var r = 0; r < probes.length; r++) {
    var source = probes[r].source;
    probes[r].remove();
    try { source.remove(); } catch (e) {}
  }
  return JSON.stringify(out);
})();
