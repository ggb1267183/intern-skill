from pathlib import Path

import yaml


class UniqueKeyLoader(yaml.SafeLoader):
    pass


def construct_unique_mapping(loader, node, deep=False):
    loader.flatten_mapping(node)
    result = {}
    for key_node, value_node in node.value:
        key = loader.construct_object(key_node, deep=deep)
        if key in result:
            raise ValueError("duplicate YAML key")
        result[key] = loader.construct_object(value_node, deep=deep)
    return result


UniqueKeyLoader.add_constructor(
    yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG,
    construct_unique_mapping,
)

root = Path(__file__).resolve().parents[1]
raw = (root / "agents" / "openai.yaml").read_bytes()
if raw.startswith(b"\xef\xbb\xbf"):
    raise ValueError("UTF-8 BOM is forbidden")
document = yaml.load(raw.decode("utf-8"), Loader=UniqueKeyLoader)
if set(document) != {"interface", "policy"}:
    raise ValueError("invalid root shape")
if set(document["interface"]) != {
    "display_name",
    "short_description",
    "default_prompt",
}:
    raise ValueError("invalid interface shape")
if document["policy"] != {"allow_implicit_invocation": True}:
    raise ValueError("invalid policy shape")

print("STRICT_YAML_FILES=1 FAILURES=0")
