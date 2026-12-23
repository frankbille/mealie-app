#!/usr/bin/env python3
"""Seed a disposable local Mealie server with realistic demo data.

Standard library only. Idempotent: existing recipes (by name or by source URL),
categories, tags, tools, units, foods and cookbooks are reused rather than
duplicated.

Usage:
    python3 scripts/seed_dev_server.py [--url http://localhost:9925] [--bulk N]
"""

from __future__ import annotations

import argparse
import json
import struct
import sys
import threading
import urllib.error
import urllib.parse
import urllib.request
import uuid
import zlib
from concurrent.futures import ThreadPoolExecutor

USER_AGENT = "mealie-seed-client/1.0"
ADMIN_USER = "changeme@example.com"
ADMIN_PASSWORD = "MyPassword"
IMPORT_THREADS = 4
IMPORT_TARGET = 20
BULK_THREADS = 8

IMPORT_URLS = [
    # bbcgoodfood.com
    "https://www.bbcgoodfood.com/recipes/chicken-mushroom-hot-pot",
    "https://www.bbcgoodfood.com/recipes/marry-me-chicken",
    "https://www.bbcgoodfood.com/recipes/spaghetti-carbonara",
    "https://www.bbcgoodfood.com/recipes/classic-scones",
    "https://www.bbcgoodfood.com/recipes/beef-stroganoff",
    "https://www.bbcgoodfood.com/recipes/chicken-tikka-masala",
    # recipetineats.com
    "https://www.recipetineats.com/beef-cheek-ragu-pasta-cook-eat-thrice/",
    "https://www.recipetineats.com/giant-hash-brown/",
    "https://www.recipetineats.com/homemade-teriyaki-sauce/",
    "https://www.recipetineats.com/slow-cooker-marinara-sauce/",
    "https://www.recipetineats.com/mexican-couscous-express/",
    "https://www.recipetineats.com/chili-con-carne-corn-bread-pie/",
    "https://www.recipetineats.com/kfc-oven-baked-fried-chicken-tenders/",
    "https://www.recipetineats.com/shepherds-pie-potato-skins/",
    "https://www.recipetineats.com/syrian-chicken-giant-couscous/",
    "https://www.recipetineats.com/huevos-rancheros-tortilla-bowls/",
    # loveandlemons.com
    "https://www.loveandlemons.com/spinach-and-soba-noodle-soup/",
    "https://www.loveandlemons.com/sweet-potato-pear-soup/",
    "https://www.loveandlemons.com/tomato-vegetable-curry-cardamom-yogurt/",
    "https://www.loveandlemons.com/avocado-chickpea-salad-sandwich/",
    "https://www.loveandlemons.com/carrot-oat-chocolate-chip-cookies/",
    "https://www.loveandlemons.com/chocolate-molten-lava-cake/",
    "https://www.loveandlemons.com/black-rice-spring-vegetable-pilaf/",
    "https://www.loveandlemons.com/green-garabanzo-leek-soup/",
    "https://www.loveandlemons.com/sesame-almond-asparagus-salad/",
    "https://www.loveandlemons.com/lemon-walnut-quinoa-chickpea-salad/",
    "https://www.loveandlemons.com/brown-rice-penne-pasta-bake-swiss-chard/",
    "https://www.loveandlemons.com/baked-tomato-cheese-bread-soup/",
    "https://www.loveandlemons.com/zucchini-carpaccio-salad/",
    # valdemarsro.dk (Danish)
    "https://www.valdemarsro.dk/kartoffelsalat/",
    "https://www.valdemarsro.dk/kylling-med-parmesan/",
    "https://www.valdemarsro.dk/kartoffelmos/",
    "https://www.valdemarsro.dk/safranboller/",
    "https://www.valdemarsro.dk/kyllingesuppe-med-groenkaal-og-groent/",
    "https://www.valdemarsro.dk/pho-ga-vietnamesisk-nudelsuppe/",
    "https://www.valdemarsro.dk/gulerodskage_opskrift/",
    "https://www.valdemarsro.dk/aeggekage-opskrift/",
    "https://www.valdemarsro.dk/espresso-chokoladekage/",
    "https://www.valdemarsro.dk/chokolade-banankage/",
    "https://www.valdemarsro.dk/hjemmelavet-gul-karry-pasta-til-asiatiske-retter/",
]

CATEGORIES = ["Dinner", "Soup", "Baking", "Breakfast", "Salads"]
TAGS = [
    "quick",
    "vegetarian",
    "budget",
    "family favourite",
    "make ahead",
    "one pot",
    "kid friendly",
    "weeknight",
]
TOOLS = ["Dutch oven", "Stick blender", "Baking sheet", "Chef's knife"]

# (name, abbreviation, plural name) for units used by the hand-made recipes.
UNITS = {
    "gram": ("g", "grams"),
    "liter": ("l", "liters"),
    "deciliter": ("dl", "deciliters"),
    "tablespoon": ("tbsp", "tablespoons"),
    "teaspoon": ("tsp", "teaspoons"),
    "clove": ("clove", "cloves"),
    "piece": ("pc", "pieces"),
    "stk": ("stk", "stk"),
    "spsk": ("spsk", "spsk"),
    "tsk": ("tsk", "tsk"),
    "fed": ("fed", "fed"),
    "kvist": ("kvist", "kviste"),
}

FOODS = [
    "olive oil", "onion", "garlic", "carrot", "red lentils", "chopped tomatoes",
    "vegetable stock", "cumin", "smoked paprika", "lemon juice", "parsley",
    "kyllingelår", "olivenolie", "paprika", "hvidløg", "kartofler", "rødløg",
    "hønsebouillon", "timian", "citron", "salt",
]


class ApiError(Exception):
    def __init__(self, status: int, body: str):
        super().__init__(f"HTTP {status}: {body[:300]}")
        self.status = status
        self.body = body


class Client:
    def __init__(self, base_url: str):
        self.base = base_url.rstrip("/")
        self.token = ""

    def login(self) -> None:
        data = urllib.parse.urlencode(
            {"username": ADMIN_USER, "password": ADMIN_PASSWORD}
        ).encode()
        req = urllib.request.Request(
            self.base + "/api/auth/token",
            data=data,
            method="POST",
            headers={
                "Content-Type": "application/x-www-form-urlencoded",
                "User-Agent": USER_AGENT,
                "Accept": "application/json",
            },
        )
        with urllib.request.urlopen(req, timeout=30) as resp:
            self.token = json.loads(resp.read())["access_token"]

    def _headers(self, extra: dict | None = None) -> dict:
        headers = {
            "Authorization": f"Bearer {self.token}",
            "User-Agent": USER_AGENT,
            "Accept": "application/json",
        }
        if extra:
            headers.update(extra)
        return headers

    def request(self, method: str, path: str, body=None, raw=None, timeout=180):
        """Send a request. `body` is JSON-encoded; `raw` is (bytes, content_type)."""
        data = None
        headers = self._headers()
        if raw is not None:
            data, content_type = raw
            headers["Content-Type"] = content_type
        elif body is not None:
            data = json.dumps(body).encode()
            headers["Content-Type"] = "application/json"
        req = urllib.request.Request(
            self.base + path, data=data, method=method, headers=headers
        )
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                payload = resp.read()
        except urllib.error.HTTPError as exc:
            raise ApiError(exc.code, exc.read().decode(errors="replace")) from None
        return json.loads(payload) if payload else None

    def get_bytes(self, path: str) -> tuple[bytes, str]:
        req = urllib.request.Request(self.base + path, headers=self._headers())
        with urllib.request.urlopen(req, timeout=60) as resp:
            return resp.read(), resp.headers.get("Content-Type", "")

    def paginate(self, path: str, params: dict | None = None) -> list[dict]:
        items: list[dict] = []
        page = 1
        while True:
            query = dict(params or {}, page=page, perPage=100)
            result = self.request("GET", f"{path}?{urllib.parse.urlencode(query)}")
            batch = result["items"] if isinstance(result, dict) else result
            items.extend(batch)
            total = result.get("total") if isinstance(result, dict) else None
            if not batch or total is None or len(items) >= total:
                break
            page += 1
        return items


def multipart(fields: dict[str, str], file_field: str, filename: str,
              content: bytes, content_type: str) -> tuple[bytes, str]:
    boundary = uuid.uuid4().hex
    parts: list[bytes] = []
    for name, value in fields.items():
        parts.append(
            f'--{boundary}\r\nContent-Disposition: form-data; name="{name}"\r\n\r\n'
            f"{value}\r\n".encode()
        )
    parts.append(
        f'--{boundary}\r\nContent-Disposition: form-data; name="{file_field}"; '
        f'filename="{filename}"\r\nContent-Type: {content_type}\r\n\r\n'.encode()
        + content + b"\r\n"
    )
    parts.append(f"--{boundary}--\r\n".encode())
    return b"".join(parts), f"multipart/form-data; boundary={boundary}"


def by_name(items: list[dict]) -> dict[str, dict]:
    return {item["name"].strip().lower(): item for item in items}


def ensure_organizer(client: Client, kind: str, singular: str,
                     names: list[str]) -> dict[str, dict]:
    """Return {name: item} for organizer `kind` (categories/tags/tools), creating missing ones."""
    existing = by_name(client.paginate(f"/api/organizers/{kind}"))
    result = {}
    for name in names:
        item = existing.get(name.lower())
        if item is None:
            item = client.request("POST", f"/api/organizers/{kind}", {"name": name})
            print(f"  created {singular}: {name}")
        result[name] = item
    return result


def ensure_unit(client: Client, existing: dict[str, dict], name: str) -> dict:
    if name.lower() in existing:
        return existing[name.lower()]
    abbrev, plural = UNITS[name]
    unit = client.request("POST", "/api/units", {
        "name": name,
        "pluralName": plural,
        "abbreviation": abbrev,
        "pluralAbbreviation": abbrev,
        "useAbbreviation": False,
        "fraction": True,
    })
    existing[name.lower()] = unit
    return unit


def ensure_food(client: Client, existing: dict[str, dict], name: str) -> dict:
    if name.lower() in existing:
        return existing[name.lower()]
    food = client.request("POST", "/api/foods", {"name": name})
    existing[name.lower()] = food
    return food


def patch_recipe(client: Client, slug: str, changes: dict) -> dict:
    """Fetch the full recipe, apply `changes`, and PATCH the whole object back."""
    current = client.request("GET", f"/api/recipes/{slug}")
    current.update(changes)
    return client.request("PATCH", f"/api/recipes/{slug}", current)


def organizer_ref(item: dict) -> dict:
    return {"id": item["id"], "name": item["name"], "slug": item["slug"]}


def url_key(url: str) -> str:
    """Normalise a URL so http/https, www. and trailing slashes compare equal."""
    key = url.lower().split("://", 1)[-1].rstrip("/")
    return key[4:] if key.startswith("www.") else key


def import_urls(client: Client, existing_urls: set[str]) -> list[dict]:
    """Import public recipe URLs with a small thread pool until IMPORT_TARGET is reached.

    `existing_urls` holds normalised keys of recipes already imported; those count
    towards the target so re-runs do not keep importing new recipes.
    """
    lock = threading.Lock()
    successes: list[str] = []
    created: list[dict] = []
    already = sum(1 for url in IMPORT_URLS if url_key(url) in existing_urls)
    print(f"  {already} candidate URLs already imported")

    def worker(url: str) -> None:
        with lock:
            if already + len(successes) >= IMPORT_TARGET:
                return
        if url_key(url) in existing_urls:
            return
        try:
            slug = client.request("POST", "/api/recipes/create/url", {"url": url})
        except ApiError as exc:
            print(f"  skip {url}: {exc}")
            return
        except (urllib.error.URLError, TimeoutError) as exc:
            print(f"  skip {url}: {exc}")
            return
        with lock:
            successes.append(url)
            created.append({"slug": slug, "url": url})
            print(f"  imported {slug} ({already + len(successes)}/{IMPORT_TARGET})")

    with ThreadPoolExecutor(max_workers=IMPORT_THREADS) as pool:
        list(pool.map(worker, IMPORT_URLS))
    return created


def assign_organizers(client: Client, recipes: list[dict], cats: dict, tags: dict,
                      tools: dict) -> None:
    """Round-robin categories, tags and tools across the imported recipes."""
    cat_list = list(cats.values())
    tag_list = list(tags.values())
    tool_list = list(tools.values())
    for i, recipe in enumerate(recipes):
        changes = {
            "recipeCategory": [organizer_ref(cat_list[i % len(cat_list)])],
            "tags": [
                organizer_ref(tag_list[i % len(tag_list)]),
                organizer_ref(tag_list[(i * 3 + 1) % len(tag_list)]),
            ],
        }
        if i % 3 == 0:
            changes["tools"] = [organizer_ref(tool_list[i % len(tool_list)])]
        patch_recipe(client, recipe["slug"], changes)
    print(f"  assigned organizers to {len(recipes)} recipes")


def build_ingredients(items: list[tuple]) -> tuple[list[dict], dict[str, str]]:
    """items: (key, quantity, unit_obj|None, food_obj|None, note, section_title|None, display)."""
    ingredients: list[dict] = []
    refs: dict[str, str] = {}
    for key, quantity, unit, food, note, section, display in items:
        ref_id = str(uuid.uuid4())
        refs[key] = ref_id
        ingredients.append({
            "quantity": quantity,
            "unit": unit,
            "food": food,
            "note": note,
            "display": display,
            "title": section,
            "originalText": None,
            "referenceId": ref_id,
            "referencedRecipe": None,
            "substitutions": [],
        })
    return ingredients, refs


def build_steps(steps: list[dict], refs: dict[str, str]) -> list[dict]:
    """steps: dicts with title, text, duration (seconds or None), refs (list of ingredient keys)."""
    out = []
    for step in steps:
        out.append({
            "id": str(uuid.uuid4()),
            "title": step.get("title"),
            "summary": None,
            "text": step["text"],
            "ingredientReferences": [{"referenceId": refs[k]} for k in step.get("refs", [])],
            "noteReferences": [],
            "durationSeconds": step.get("duration"),
        })
    return out


def structured_recipes(client: Client, units: dict, foods: dict, cats: dict,
                       tags: dict, tools: dict) -> dict[str, str]:
    """Create/update the two hand-made recipes. Returns {name: slug}."""
    def U(name):
        return ensure_unit(client, units, name)

    def F(name):
        return ensure_food(client, foods, name)

    def unit_ref(name):
        return U(name)

    # ---- English: Red lentil and tomato soup -----------------------------
    en_items = [
        ("oil", 1, U("tablespoon"), F("olive oil"), None, "Soup base", "1 tbsp olive oil"),
        ("onion", 1, U("piece"), F("onion"), "finely chopped", None, "1 pc onion, finely chopped"),
        ("carrot", 1, U("piece"), F("carrot"), "diced", None, "1 pc carrot, diced"),
        ("garlic", 2, U("clove"), F("garlic"), "minced", None, "2 cloves garlic, minced"),
        ("lentils", 200, U("gram"), F("red lentils"), "rinsed", "Lentils and tomatoes", "200 g red lentils, rinsed"),
        ("tomatoes", 400, U("gram"), F("chopped tomatoes"), "tinned", None, "400 g chopped tomatoes"),
        ("stock", 1, U("liter"), F("vegetable stock"), None, None, "1 l vegetable stock"),
        ("cumin", 1, U("teaspoon"), F("cumin"), "ground", None, "1 tsp cumin"),
        ("paprika", 1, U("teaspoon"), F("smoked paprika"), None, None, "1 tsp smoked paprika"),
        ("lemon", 2, U("tablespoon"), F("lemon juice"), "freshly squeezed", "To finish", "2 tbsp lemon juice"),
        ("parsley", None, None, F("parsley"), "to garnish", None, "Fresh parsley, chopped"),
    ]
    en_ingredients, en_refs = build_ingredients(en_items)
    en_steps = build_steps([
        {"title": "Soften the base",
         "text": "Heat the **olive oil** in a large pot over medium heat. Add the onion and carrot "
                 "and cook for 8 minutes, stirring, until soft.",
         "duration": 480, "refs": ["oil", "onion", "carrot"]},
        {"title": "Soften the base",
         "text": "Stir in the garlic, cumin and smoked paprika and cook for 1 minute until fragrant.",
         "duration": 60, "refs": ["garlic", "cumin", "paprika"]},
        {"title": "Simmer",
         "text": "Add the lentils, tomatoes and stock. Bring to a boil, then reduce the heat and "
                 "simmer for 20 minutes, until the lentils have broken down.",
         "duration": 1200, "refs": ["lentils", "tomatoes", "stock"]},
        {"title": "Finish",
         "text": "Blend with a stick blender until smooth and stir in the lemon juice.\n\n"
                 "- Add more stock if the soup is too thick\n"
                 "- Season with salt and pepper\n\n"
                 "**Tip:** scatter the parsley over each bowl before serving.",
         "duration": None, "refs": ["lemon", "parsley"]},
    ], en_refs)
    en_changes = {
        "name": "Red Lentil and Tomato Soup",
        "description": "A smoky, comforting lentil soup that comes together in under 45 minutes.",
        "recipeServings": 4,
        "recipeYieldQuantity": 4,
        "recipeYield": "4 servings",
        "prepTime": "10 minutes", "prepTimeSeconds": 600,
        "performTime": "30 minutes", "performTimeSeconds": 1800,
        "totalTime": "40 minutes", "totalTimeSeconds": 2400,
        "recipeIngredient": en_ingredients,
        "recipeInstructions": en_steps,
        "notes": [{"title": "Make ahead", "text": "Keeps for 4 days in the fridge and freezes well."}],
        "nutrition": {"calories": "210", "proteinContent": "12 g", "fatContent": "6 g",
                      "carbohydrateContent": "30 g", "fiberContent": "9 g"},
        "settings": {"public": False, "showNutrition": True, "showAssets": True},
        "recipeCategory": [organizer_ref(cats["Soup"])],
        "tags": [organizer_ref(tags["vegetarian"]), organizer_ref(tags["one pot"]),
                 organizer_ref(tags["budget"])],
        "tools": [organizer_ref(tools["Dutch oven"]), organizer_ref(tools["Stick blender"])],
    }

    # ---- Danish: Ovnbagte kyllingelår med kartofler og timian -----------
    da_items = [
        ("kylling", 8, unit_ref("stk"), F("kyllingelår"), None, "Kylling", "8 stk kyllingelår"),
        ("olie", 2, unit_ref("spsk"), F("olivenolie"), None, None, "2 spsk olivenolie"),
        ("paprika", 1, unit_ref("tsk"), F("paprika"), None, None, "1 tsk paprika"),
        ("hvidloeg", 2, unit_ref("fed"), F("hvidløg"), "presset", None, "2 fed hvidløg, presset"),
        ("kartofler", 800, U("gram"), F("kartofler"), "skåret i både", "Grøntsager", "800 g kartofler, skåret i både"),
        ("loeg", 1, unit_ref("stk"), F("rødløg"), "i både", None, "1 stk rødløg, i både"),
        ("bouillon", 2, unit_ref("deciliter"), F("hønsebouillon"), None, None, "2 dl hønsebouillon"),
        ("timian", 4, unit_ref("kvist"), F("timian"), None, None, "4 kviste timian"),
        ("citron", 1, unit_ref("stk"), F("citron"), "i både", "Servering", "1 stk citron, i både"),
        ("salt", None, None, F("salt"), "og peber efter smag", None, "Salt og peber"),
    ]
    da_ingredients, da_refs = build_ingredients(da_items)
    da_steps = build_steps([
        {"title": "Marinade",
         "text": "Bland olivenolie, paprika og presset hvidløg i en skål. Gnid kyllingelårene "
                 "med blandingen og lad dem stå i **15 minutter** ved stuetemperatur.",
         "duration": 900, "refs": ["olie", "paprika", "hvidloeg", "kylling"]},
        {"title": "Ovnen",
         "text": "Forvarm ovnen til 200 °C. Læg kartoflerne, rødløget og timianen i en stor ovnfast form.",
         "duration": None, "refs": ["kartofler", "loeg", "timian"]},
        {"title": "Ovnen",
         "text": "Læg kyllingelårene oven på, hæld bouillonen over og bag i 1 time og 15 minutter, "
                 "til kødet er gennemstegt.\n\n"
                 "- Kødtermometeret skal vise mindst 74 °C",
         "duration": 4500, "refs": ["kylling", "bouillon"]},
        {"title": "Servering",
         "text": "Pres citronen over og smag til med salt og peber.\n\n"
                 "**Tip:** lad kyllingen hvile i **5 minutter** inden servering.",
         "duration": 300, "refs": ["citron", "salt"]},
    ], da_refs)
    da_changes = {
        "name": "Ovnbagte kyllingelår med kartofler og timian",
        "description": "Sprøde kyllingelår og kartofler fra ovnen. Nemt hverdagsmad til hele familien.",
        "recipeServings": 4,
        "recipeYieldQuantity": 4,
        "recipeYield": "4 portioner",
        "prepTime": "15 minutter", "prepTimeSeconds": 900,
        "performTime": "75 minutter", "performTimeSeconds": 4500,
        "totalTime": "90 minutter", "totalTimeSeconds": 5400,
        "recipeIngredient": da_ingredients,
        "recipeInstructions": da_steps,
        "notes": [{"title": "Tip", "text": "Kan forberedes om morgenen og bages om aftenen."}],
        "nutrition": {"calories": "640", "proteinContent": "48 g", "fatContent": "32 g",
                      "carbohydrateContent": "35 g"},
        "settings": {"public": False, "showNutrition": True, "showAssets": True},
        "recipeCategory": [organizer_ref(cats["Dinner"])],
        "tags": [organizer_ref(tags["family favourite"]), organizer_ref(tags["kid friendly"]),
                 organizer_ref(tags["weeknight"])],
        "tools": [organizer_ref(tools["Baking sheet"])],
    }

    slugs = {}
    for label, changes in (("en", en_changes), ("da", da_changes)):
        name = changes["name"]
        slug = find_recipe_slug(client, name)
        if slug is None:
            slug = client.request("POST", "/api/recipes", {"name": name})
            print(f"  created structured recipe ({label}): {slug}")
        else:
            print(f"  structured recipe ({label}) exists: {slug}, updating")
        patch_recipe(client, slug, changes)
        slugs[name] = slug
    return slugs


def find_recipe_slug(client: Client, name: str) -> str | None:
    result = client.request(
        "GET", "/api/recipes?" + urllib.parse.urlencode({"search": name, "perPage": 100})
    )
    for item in result["items"]:
        if item["name"] == name:
            return item["slug"]
    return None


def upload_image(client: Client, slug: str, image: bytes, content_type: str) -> None:
    extension = "webp" if "webp" in content_type else "jpg"
    raw = multipart({"extension": extension}, "image", f"photo.{extension}", image,
                    f"image/{'webp' if extension == 'webp' else 'jpeg'}")
    client.request("PUT", f"/api/recipes/{slug}/image", raw=raw)


def create_cookbooks(client: Client, cats: dict, tags: dict) -> None:
    specs = [
        ("Weeknight Dinners", "Quick dinners for busy weeknights.",
         'recipe_category.name IN ["Dinner"]'),
        ("Vegetarian Favourites", "Meat-free dishes the whole family eats.",
         'tags.name IN ["vegetarian"]'),
        ("Baking and Sweets", "Cakes, cookies and bakes.",
         'recipe_category.name IN ["Baking"]'),
    ]
    existing = {c["name"]: c for c in client.paginate("/api/households/cookbooks")}
    for position, (name, description, query) in enumerate(specs, start=1):
        if name in existing:
            cookbook = existing[name]
            if cookbook.get("queryFilterString") != query or cookbook.get("position") != position:
                cookbook = client.request("PUT", f"/api/households/cookbooks/{cookbook['id']}", {
                    **cookbook, "description": description, "position": position,
                    "queryFilterString": query,
                })
                print(f"  cookbook updated: {cookbook['slug']}")
            else:
                print(f"  cookbook exists: {cookbook['slug']}")
        else:
            cookbook = client.request("POST", "/api/households/cookbooks", {
                "name": name,
                "description": description,
                "position": position,
                "public": False,
                "queryFilterString": query,
            })
            print(f"  created cookbook: {cookbook['slug']}")
        result = client.request("GET", "/api/recipes?" + urllib.parse.urlencode(
            {"cookbook": cookbook["slug"], "perPage": 100}))
        print(f"  cookbook {cookbook['slug']} returns {result['total']} recipes")


def favorites_and_ratings(client: Client, user_id: str, slugs: list[str]) -> None:
    for slug in slugs[:4]:
        client.request("POST", f"/api/users/{user_id}/favorites/{slug}")
    for index, slug in enumerate(slugs[:6]):
        client.request("POST", f"/api/users/{user_id}/ratings/{slug}",
                       {"rating": [5, 4, 4, 3, 5, 4][index], "isFavorite": index < 4})
    print(f"  favorited 4 recipes, rated {min(6, len(slugs))}")


STEP_IMAGE_RECIPE = "Folded Flatbread with Pictures"


def drawing(width: int, height: int, background: tuple, discs: list) -> bytes:
    """A PNG of filled circles (x, y, radius as fractions of the size, colour), so no image files are needed."""
    rows = bytearray()
    for y in range(height):
        row = [background] * width
        for cx, cy, r, colour in discs:
            radius, dy = r * min(width, height), y - cy * height
            if abs(dy) < radius:
                half = int((radius * radius - dy * dy) ** 0.5)
                left, right = max(0, int(cx * width) - half), min(width, int(cx * width) + half)
                row[left:right] = [colour] * (right - left)
        rows.append(0)
        for pixel in row:
            rows.extend(pixel)

    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    header = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(bytes(rows))) + chunk(b"IEND", b"")


def step_image_recipe(client: Client) -> None:
    """A recipe whose steps hold uploaded pictures, inserted the way Mealie's editor does. Created once."""
    slug = find_recipe_slug(client, STEP_IMAGE_RECIPE)
    if slug and client.request("GET", f"/api/recipes/{slug}").get("assets"):
        print(f"  step image recipe exists: {slug}")
        return
    slug = slug or client.request("POST", "/api/recipes", {"name": STEP_IMAGE_RECIPE})
    recipe_id = client.request("GET", f"/api/recipes/{slug}")["id"]
    board, dough, crust = (112, 78, 56), (236, 214, 170), (190, 130, 70)
    pictures = {
        "rolled": drawing(1200, 800, board, [(0.5, 0.5, 0.42, dough), (0.42, 0.4, 0.05, crust), (0.6, 0.62, 0.04, crust)]),
        "folded": drawing(700, 1000, (60, 90, 80), [(0.5, 0.35, 0.3, dough), (0.5, 0.62, 0.3, dough), (0.5, 0.48, 0.16, crust)]),
        "baked": drawing(1200, 800, (40, 40, 46), [(0.5, 0.5, 0.4, crust), (0.38, 0.45, 0.09, dough), (0.62, 0.55, 0.11, dough)]),
    }
    tags = {}
    for name, png in pictures.items():
        raw = multipart({"name": name, "icon": "mdi-file-image", "extension": "png"}, "file", f"{name}.png", png, "image/png")
        asset = client.request("POST", f"/api/recipes/{slug}/assets", raw=raw)
        tags[name] = f"/api/media/recipes/{recipe_id}/assets/{asset['fileName']}"

    def tag(name: str) -> str:
        return f'<img src="{tags[name]}" height="100%" width="100%"/>'

    steps = build_steps([
        {"text": "Roll the dough into a thin round and let it rest for 10 minutes." + tag("rolled")},
        {"text": f"Fold the sides over the middle.\n\n![Folded dough]({tags['folded']})\n\nPress the edges down."},
        {"text": tag("baked")},
    ], {})
    patch_recipe(client, slug, {
        "description": "A small recipe for trying out pictures inside the steps.",
        "dateAdded": "2020-01-01",
        "recipeIngredient": build_ingredients([("flour", None, None, None, "3 dl flour", None, "3 dl flour")])[0],
        "recipeInstructions": steps,
        "settings": {"public": False, "showNutrition": False, "showAssets": True},
    })
    print(f"  created step image recipe: {slug}")


def create_bulk(client: Client, count: int, existing_names: set[str]) -> None:
    names = [f"Bulk Recipe {i:04d}" for i in range(1, count + 1)]
    names = [n for n in names if n not in existing_names]

    def make(name: str) -> None:
        slug = client.request("POST", "/api/recipes", {"name": name})
        patch_recipe(client, slug, {
            "description": f"Bulk test recipe {name}.",
            "recipeIngredient": [],
            "recipeInstructions": [{
                "id": str(uuid.uuid4()), "title": None, "summary": None,
                "text": "Placeholder instruction for performance testing.",
                "ingredientReferences": [], "noteReferences": [], "durationSeconds": None,
            }],
        })

    with ThreadPoolExecutor(max_workers=BULK_THREADS) as pool:
        list(pool.map(make, names))
    print(f"  bulk created: {len(names)} recipes")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--url", default="http://localhost:9925", help="Mealie base URL")
    parser.add_argument("--bulk", type=int, default=0, help="extra simple recipes to create")
    parser.add_argument("--step-images", action="store_true", help="only ensure the recipe with pictures in its steps")
    args = parser.parse_args()

    client = Client(args.url)
    client.login()
    me = client.request("GET", "/api/users/self")
    print(f"logged in as {me['username']}")

    if args.step_images:
        step_image_recipe(client)
        return 0

    print("existing recipes:")
    recipes = client.paginate("/api/recipes")
    existing_names = {r["name"] for r in recipes}
    existing_urls = {url_key(r["orgURL"]) for r in recipes if r.get("orgURL")}
    print(f"  {len(recipes)} found")

    print("importing recipes from URLs:")
    imported = import_urls(client, existing_urls)
    print(f"  {len(imported)} new imports")

    print("organizers:")
    cats = ensure_organizer(client, "categories", "category", CATEGORIES)
    tags = ensure_organizer(client, "tags", "tag", TAGS)
    tools = ensure_organizer(client, "tools", "tool", TOOLS)

    print("units and foods:")
    units = {u["name"].lower(): u for u in client.paginate("/api/units")}
    foods = {f["name"].lower(): f for f in client.paginate("/api/foods")}
    for name in UNITS:
        ensure_unit(client, units, name)
    for name in FOODS:
        ensure_food(client, foods, name)
    print(f"  {len(UNITS)} units, {len(FOODS)} foods ensured")

    print("structured recipes:")
    structured = structured_recipes(client, units, foods, cats, tags, tools)

    all_recipes = client.paginate("/api/recipes")
    url_recipes = [r for r in all_recipes if r.get("orgURL")]

    print("assigning organizers:")
    assign_organizers(client, url_recipes, cats, tags, tools)

    print("images:")
    image_bytes, image_type, source_id = None, "", None
    for recipe in url_recipes:
        if not recipe.get("image"):
            continue
        try:
            image_bytes, image_type = client.get_bytes(
                f"/api/media/recipes/{recipe['id']}/images/original.webp")
            source_id = recipe["slug"]
            break
        except ApiError:
            continue
    if image_bytes:
        for slug in structured.values():
            upload_image(client, slug, image_bytes, image_type)
        print(f"  uploaded image from {source_id} to {len(structured)} structured recipes")
    else:
        print("  WARNING: no imported recipe image available")

    print("step images:")
    step_image_recipe(client)

    print("cookbooks:")
    create_cookbooks(client, cats, tags)

    print("favorites and ratings:")
    fav_slugs = [r["slug"] for r in url_recipes[:6]] + list(structured.values())
    favorites_and_ratings(client, me["id"], fav_slugs)

    if args.bulk > 0:
        print(f"bulk: {args.bulk} recipes")
        create_bulk(client, args.bulk, existing_names)

    total = client.request("GET", "/api/recipes?perPage=1")["total"]
    print(f"done. total recipes on server: {total}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
