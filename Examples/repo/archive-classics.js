// CloudStream iOS — sample JavaScript plugin.
//
// Every plugin declares a `manifest` and up to four functions. All of them may be
// plain or `async` functions; http calls are synchronous, so no await is needed.
//
//   getMainPage()   -> [{ name, items: [Item] }]                   (optional)
//   search(query)   -> [Item]
//   load(url)       -> { name, url, type, poster, background, year, plot, tags,
//                        episodes: [{ name, season, episode, data, poster, runtime }],
//                        data }   // `data` alone (no episodes) = a movie
//   loadLinks(data) -> { links: [{ url, name, source, quality, isM3u8, referer, headers }],
//                        subtitles: [{ url, lang }] }
//
//   Item = { name, url, type: "Movie" | "TvSeries" | "Anime" | ..., poster, year, rating }
//
// Available helpers: http.get(url, headers), http.post(url, body, headers)
// -> { status, ok, text, url, headers, json() }, console.log, atob, btoa.
// Requests are only allowed to the hosts listed in allowedDomains.

var manifest = {
  internalName: "ArchiveClassics",
  displayName: "Archive Classics",
  mainUrl: "https://archive.org",
  language: "en",
  types: ["Movie", "TvSeries"],
  allowedDomains: ["archive.org"],
  version: 1
};

var VIDEO_EXT = /\.(mp4|m4v|mov)$/i;
var SUB_EXT = /\.(srt|vtt)$/i;

function advancedSearch(query, rows) {
  var url = "https://archive.org/advancedsearch.php?q=" + encodeURIComponent(query) +
    "&fl[]=identifier&fl[]=title&fl[]=year&sort[]=downloads+desc&rows=" + (rows || 30) + "&output=json";
  var res = http.get(url);
  if (!res.ok) throw new Error("archive.org search failed (HTTP " + res.status + ")");
  return res.json().response.docs.map(function (doc) {
    return {
      name: doc.title || doc.identifier,
      url: "https://archive.org/details/" + doc.identifier,
      type: "Movie",
      poster: "https://archive.org/services/img/" + doc.identifier,
      year: doc.year
    };
  });
}

function metadata(identifier) {
  var res = http.get("https://archive.org/metadata/" + identifier);
  if (!res.ok) throw new Error("archive.org metadata failed (HTTP " + res.status + ")");
  return res.json();
}

function identifierFrom(url) {
  var match = /\/details\/([^\/?#]+)/.exec(url);
  return match ? match[1] : url;
}

function fileUrl(identifier, name) {
  return "https://archive.org/download/" + identifier + "/" + name.split("/").map(encodeURIComponent).join("/");
}

// Archive items often contain the same video in several encodings
// ("Part1.mp4", "Part1_512kb.mp4"). Group them by base name, one group per episode.
function videoGroups(files) {
  var groups = {};
  var order = [];
  files.forEach(function (f) {
    if (!VIDEO_EXT.test(f.name)) return;
    var base = f.name.replace(VIDEO_EXT, "").replace(/(_512kb|\.ia|_edit)$/i, "");
    if (!groups[base]) { groups[base] = []; order.push(base); }
    groups[base].push(f);
  });
  order.sort(function (a, b) { return a.localeCompare(b, undefined, { numeric: true }); });
  return order.map(function (base) { return { base: base, files: groups[base] }; });
}

function getMainPage() {
  return [
    { name: "Silent Films", items: advancedSearch("collection:(silent_films) AND mediatype:(movies)", 24) },
    { name: "Classic Serials", items: advancedSearch("collection:(serials) AND mediatype:(movies)", 24) },
    { name: "Classic TV", items: advancedSearch("collection:(classic_tv) AND mediatype:(movies)", 24) }
  ];
}

function search(query) {
  var q = String(query).replace(/[()"]/g, " ").trim();
  if (!q) return [];
  return advancedSearch("title:(" + q + ") AND mediatype:(movies)", 40);
}

function load(url) {
  var id = identifierFrom(url);
  var meta = metadata(id);
  var m = meta.metadata || {};
  var description = Array.isArray(m.description) ? m.description.join("\n") : (m.description || "");
  var groups = videoGroups(meta.files || []);
  var poster = "https://archive.org/services/img/" + id;
  var result = {
    name: m.title || id,
    url: "https://archive.org/details/" + id,
    type: groups.length > 1 ? "TvSeries" : "Movie",
    poster: poster,
    background: poster,
    year: m.year || m.date,
    plot: description.replace(/<[^>]+>/g, "").trim(),
    tags: [].concat(m.subject || []).slice(0, 6)
  };
  if (groups.length > 1) {
    result.episodes = groups.map(function (g, i) {
      return { name: g.base.replace(/[_-]+/g, " "), season: 1, episode: i + 1, data: id + "|" + g.base };
    });
  } else {
    result.data = id + "|" + (groups.length ? groups[0].base : "");
  }
  return result;
}

function loadLinks(data) {
  var parts = String(data).split("|");
  var id = parts[0];
  var base = parts.slice(1).join("|");
  var files = metadata(id).files || [];
  var group = videoGroups(files).filter(function (g) { return !base || g.base === base; })[0];
  if (!group) return { links: [], subtitles: [] };

  var links = group.files
    .sort(function (a, b) { return Number(b.size || 0) - Number(a.size || 0); })
    .map(function (f) {
      var mb = Number(f.size) >= 1048576 ? " • " + Math.round(Number(f.size) / 1048576) + " MB" : "";
      return {
        url: fileUrl(id, f.name),
        name: f.format || "MP4",
        source: "Internet Archive",
        quality: (f.height ? f.height + "p" : (f.format || "MP4")) + mb,
        isM3u8: false
      };
    });

  var subtitles = files
    .filter(function (f) { return SUB_EXT.test(f.name) && (!base || f.name.indexOf(base) === 0 || files.length < 20); })
    .map(function (f) {
      var lang = (/\.([a-z]{2,3})\.(srt|vtt)$/i.exec(f.name) || [])[1];
      return { url: fileUrl(id, f.name), lang: lang ? lang.toUpperCase() : f.name.replace(SUB_EXT, "") };
    });

  return { links: links, subtitles: subtitles };
}
