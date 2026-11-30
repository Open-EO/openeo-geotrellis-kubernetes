#!/usr/bin/env -S sh -c 'exec cwltool "$0" --cube https://raw.githubusercontent.com/Open-EO/openeo-geopyspark-driver/refs/heads/master/docker/local_batch_job/example_stac_catalog/collection.json "$@"'
cwlVersion: v1.2
class: CommandLineTool
doc: |
  Receives an openEO datacube as a STAC catalog URL (or local path) and outputs it again
  as a self-contained STAC collection: every asset is downloaded and links are made relative.
requirements:
  - class: DockerRequirement
    dockerPull: ghcr.io/open-eo/example-stac-catalog:1.1.0
  - class: NetworkAccess
    networkAccess: true
  - class: ResourceRequirement
    ramMin: 1000
    ramMax: 1000
    coresMin: 1
    coresMax: 1
baseCommand: ["python", "-c"]
arguments:
  - position: 0
    # Inline Python script. CWL silently substitutes "$(...)" here, so escape it as "\$(...)".
    valueFrom: |
      import json
      import os
      import sys
      import urllib.request
      from urllib.parse import urljoin, urlsplit


      def is_url(href):
          return href.startswith(("http://", "https://"))


      def resolve(href, base):
          # Presigned links are absolute; relative links (local mode) are resolved against the parent doc.
          if is_url(href) or os.path.isabs(href):
              return href
          return urljoin(base, href) if is_url(base) else os.path.join(os.path.dirname(base), href)


      def read_bytes(href):
          if is_url(href):
              with urllib.request.urlopen(href, timeout=300) as resp:
                  return resp.read()
          with open(href, "rb") as f:
              return f.read()


      def read_json(href):
          return json.loads(read_bytes(href))


      def log(msg):
          # Don't log full hrefs: presigned URLs carry credentials in their query string.
          print(json.dumps({"message": msg}), file=sys.stderr, flush=True)


      root_href = sys.argv[1]
      catalog = read_json(root_href)
      if catalog.get("type") == "Collection":
          collection, collection_href = catalog, root_href
      else:
          child = next(l for l in catalog["links"] if l["rel"] == "child")
          collection_href = resolve(child["href"], root_href)
          collection = read_json(collection_href)

      item_links = []
      for link in collection["links"]:
          if link["rel"] != "item":
              continue
          item = read_json(resolve(link["href"], collection_href))
          item_href = resolve(link["href"], collection_href)
          for asset_id, asset in item["assets"].items():
              name = f"{item['id']}_{os.path.basename(urlsplit(asset['href']).path)}"
              with open(name, "wb") as out:
                  out.write(read_bytes(resolve(asset["href"], item_href)))
              asset["href"] = f"./{name}"
              log(f"Copied asset {asset_id!r} of item {item['id']!r} to {name}")
          item["links"] = [
              {"rel": "root", "href": "./collection.json", "type": "application/json"},
              {"rel": "parent", "href": "./collection.json", "type": "application/json"},
              {"rel": "collection", "href": "./collection.json", "type": "application/json"},
          ]
          item["collection"] = collection["id"]
          with open(f"{item['id']}.json", "w") as f:
              json.dump(item, f, indent=2)
          item_links.append({"rel": "item", "href": f"./{item['id']}.json", "type": "application/geo+json"})

      collection["links"] = [
          {"rel": "root", "href": "./collection.json", "type": "application/json"},
          *item_links,
      ]
      with open("collection.json", "w") as f:
          json.dump(collection, f, indent=2)
      log(f"Wrote collection {collection['id']!r} with {len(item_links)} items")
inputs:
  cube:
    type: string
    inputBinding:
      position: 1
outputs:
  output:
    type: Directory
    outputBinding:
      glob: .
