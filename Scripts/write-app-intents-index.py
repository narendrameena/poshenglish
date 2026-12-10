#!/usr/bin/env python3
"""Writes Metadata.appintents for PoshEnglish from the compiler's .swiftconstvalues.

Siri, Spotlight and the Shortcuts app only list an app's actions when its bundle
carries this index. Xcode's appintentsmetadataprocessor normally writes it; this
script covers a Mac that has only the Command Line Tools.

It handles actions that take no parameters and hand back no value, plus one
AppShortcutsProvider. That is everything PoshEnglish puts in front of Siri.
Any other action is left out of the index and named in the output.

Usage: write-app-intents-index.py <folder to search for .swiftconstvalues> <Resources folder>
"""
import glob
import json
import os
import sys

TOOLS_VERSION = "17F113"
AVAILABILITY = {"LNPlatformNameWildcard": {"introducedVersion": "*"}}
PLAIN_RESULTS = {"AppIntents.IntentResult", "AppIntents.ProvidesDialog"}


def localized(text):
    return {"alternatives": [], "key": text}


def literal(properties, label):
    for item in properties:
        if item.get("label") == label and item.get("valueKind") == "RawLiteral":
            return item.get("value")
    return None


def phrase_text(phrase):
    kind = phrase.get("valueKind")
    if kind == "RawLiteral":
        return phrase.get("value")
    if kind != "InterpolatedStringLiteral":
        return None
    parts = []
    for segment in phrase["value"].get("segments", []):
        if segment.get("valueKind") == "RawLiteral":
            parts.append(segment.get("value", ""))
        elif segment.get("valueKind") == "Enum" and segment["value"].get("name") == "applicationName":
            parts.append("${applicationName}")
        else:
            return None
    return "".join(parts)


def action_entry(entry):
    """Returns (identifier, action) or (identifier, reason it was skipped)."""
    identifier = entry["typeName"].split(".")[-1]
    properties = entry.get("properties", [])
    if any(str(p.get("type", "")).startswith("AppIntents.IntentParameter") for p in properties):
        return identifier, "takes parameters"
    requirements = []
    for alias in entry.get("associatedTypeAliases", []):
        if alias.get("typeAliasName") == "PerformResult":
            requirements = alias.get("opaqueTypeProtocolRequirements", [])
    if not requirements or not set(requirements) <= PLAIN_RESULTS:
        return identifier, "returns a value"
    title = literal(properties, "title")
    if not title:
        return identifier, "has no literal title"

    mangled = entry.get("mangledTypeName")
    opens_app = literal(properties, "openAppWhenRun") == "true"
    discoverable = literal(properties, "isDiscoverable") != "false"
    action = {
        "assistantDefinedSchemaTraits": [],
        "assistantDefinedSchemas": [],
        "authenticationPolicy": 0,
        "availabilityAnnotations": AVAILABILITY,
        "effectiveBundleIdentifiers": [],
        "fullyQualifiedTypeName": entry["typeName"],
        "identifier": identifier,
        "isAuthPolExplicit": False,
        "isDiscoverable": discoverable,
        "mangledTypeName": mangled,
        "mangledTypeNameByBundleIdentifier": {},
        "mangledTypeNameByBundleIdentifierV2": {},
        "mangledTypeNameV2": mangled,
        "openAppWhenRun": opens_app,
        "outputFlags": 4 if "AppIntents.ProvidesDialog" in requirements else 0,
        "parameters": [],
        "presentationStyle": 0,
        "requiredCapabilities": [],
        "supportedModes": 2 if opens_app else 1,
        "systemProtocolMetadata": [],
        "systemProtocolMetadataV2": [],
        "systemProtocols": [],
        "title": localized(title),
        "typeSpecificMetadata": [],
        "visibilityMetadata": {"assistantOnly": False, "isDiscoverable": discoverable},
    }
    description = literal(properties, "description")
    if description:
        action["descriptionMetadata"] = {
            "descriptionText": localized(description),
            "searchKeywords": [],
        }
    return identifier, action


def shortcut_entries(provider, actions):
    shortcuts = []
    for item in provider.get("properties", []):
        if item.get("label") != "appShortcuts" or item.get("valueKind") != "Builder":
            continue
        for member in item["value"].get("members", []):
            element = member.get("element", {})
            if element.get("valueKind") != "InitCall":
                continue
            arguments = {a.get("label"): a for a in element["value"].get("arguments", [])}
            intent = arguments.get("intent", {}).get("type", "").split(".")[-1]
            if intent not in actions:
                print(f"  left out Siri phrases for {intent}: its action is not in the index")
                continue
            phrases = [phrase_text(p) for p in arguments.get("phrases", {}).get("value", [])]
            phrases = [p for p in phrases if p]
            if not phrases:
                continue
            shortcut = {
                "actionIdentifier": intent,
                "availabilityAnnotations": AVAILABILITY,
                "phraseTemplates": [localized(p) for p in phrases],
            }
            short_title = arguments.get("shortTitle", {})
            if short_title.get("valueKind") == "RawLiteral":
                shortcut["shortTitle"] = localized(short_title["value"])
            image = arguments.get("systemImageName", {})
            if image.get("valueKind") == "RawLiteral":
                shortcut["systemImageName"] = image["value"]
            shortcuts.append(shortcut)
    return shortcuts


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    search_root, resources = sys.argv[1], sys.argv[2]
    files = sorted(glob.glob(os.path.join(search_root, "**", "*.swiftconstvalues"), recursive=True))
    if not files:
        sys.exit("no .swiftconstvalues files found; the App Intents index was not written")

    entries = {}
    for path in files:
        with open(path, encoding="utf-8") as handle:
            for entry in json.load(handle):
                entries[entry.get("typeName")] = entry

    actions = {}
    provider = None
    for name in sorted(entries):
        entry = entries[name]
        conformances = entry.get("conformances", [])
        if "AppIntents.AppIntent" in conformances:
            identifier, result = action_entry(entry)
            if isinstance(result, dict):
                actions[identifier] = result
            else:
                print(f"  left out {identifier}: {result} (needs Xcode's indexer)")
        if "AppIntents.AppShortcutsProvider" in conformances:
            provider = entry

    index = {
        "actions": actions,
        "assistantEntities": [],
        "assistantIntentNegativePhrases": [],
        "assistantIntents": [],
        "autoShortcuts": shortcut_entries(provider, actions) if provider else [],
        "entities": {},
        "enums": [],
        "generator": {"name": "xcode-tools", "version": TOOLS_VERSION},
        "negativePhrases": [],
        "queries": {},
        "shortcutTileColor": 14,
        "version": 1,
    }
    if provider:
        index["autoShortcutProviderMangledName"] = provider.get("mangledTypeName")

    folder = os.path.join(resources, "Metadata.appintents")
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, "extract.actionsdata"), "w", encoding="utf-8") as handle:
        json.dump(index, handle, indent=2, sort_keys=True, ensure_ascii=False)
        handle.write("\n")
    with open(os.path.join(folder, "version.json"), "w", encoding="utf-8") as handle:
        handle.write('{\n"version" : "3.0",\n"toolsVersion" : "%s"\n}\n' % TOOLS_VERSION)
    print(f"App Intents index written: {len(actions)} actions, {len(index['autoShortcuts'])} with Siri phrases")


if __name__ == "__main__":
    main()
