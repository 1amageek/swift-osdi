"""Bind each BSIM sample to a declared family and exact loaded image."""
from build import digest

MODULES = {'bsim': 'bsimbulk', 'cmg': 'bsimcmg_va', 'img': 'bsimimg',
           'soi': 'bsimsoi', 'soi101': 'bsimsoi'}


def require(condition, detail):
    if not condition:
        raise RuntimeError(detail)


def select(libraries, identifiers):
    """Validate the manifest before any selected image is opened."""
    facts = {entry['id']: entry for entry in libraries}
    require(len(facts) == len(libraries), 'Duplicate manifest library ID')
    require(identifiers and len(identifiers) == len(set(identifiers)), 'Missing or duplicate selection')
    selected = {}
    images = set()
    for identifier in identifiers:
        require(identifier in facts, f'{identifier}: missing library')
        fact = facts[identifier]
        name = fact.get('descriptorName')
        require(isinstance(name, str) and name and name == MODULES.get(identifier, name),
                f'{identifier}: unexpected module name')
        require(type(fact.get('descriptorIndex')) is int and fact['descriptorIndex'] == 0,
                f'{identifier}: the single-model profile requires descriptor zero')
        require(fact['sha256'] not in images, f'{identifier}: duplicate selected image')
        images.add(fact['sha256'])
        selected[identifier] = fact
    check_images(selected)
    return selected


def check_images(selected):
    for identifier, fact in selected.items():
        require(digest(fact['path']) == fact['sha256'], f'{identifier}: artifact identity mismatch')


def check_observation(fact, observation):
    """Check fields returned by the running probe, including its verified reference."""
    require(observation.get('descriptor') == fact['descriptorName'] and
            type(observation.get('descriptorIndex')) is int and
            observation['descriptorIndex'] == fact['descriptorIndex'] and
            observation.get('imageSHA256') == fact['sha256'], f'{fact["id"]}: wrong measured image or descriptor')


def check_descriptor(fact, name, index):
    require(name == fact['descriptorName'] and type(index) is int and index == fact['descriptorIndex'],
            f'{fact["id"]}: wrong descriptor name or index')
