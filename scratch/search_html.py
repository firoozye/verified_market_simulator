with open('/home/firoozye/.gemini/antigravity-cli/brain/71b55f1f-3ccd-4f84-867b-0e0831958934/.system_generated/steps/4235/content.md', 'r') as f:
    text = f.read()

for term in ['verification', 'OCaml', 'Coq', 'Rocq', 'Knight', 'SMARS']:
    pos = 0
    count = 0
    while True:
        pos = text.find(term, pos)
        if pos == -1:
            break
        count += 1
        print(f"Match '{term}' #{count} at index {pos}:")
        snippet = text[max(0, pos-150):min(len(text), pos+150)]
        print(repr(snippet))
        print("="*40)
        pos += len(term)
