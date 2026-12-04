import json,subprocess,sys
payload=json.loads(subprocess.check_output(['xcrun','simctl','list','devices','available','-j']))
options=[]
for runtime,devices in payload['devices'].items():
 if 'iOS' not in runtime:continue
 for d in devices:
  if not d.get('isAvailable',True) or 'iPhone' not in d.get('name',''):continue
  options.append((0 if d['name'].startswith('iPhone 16') else 1,d['name'],d['udid']))
if not options:sys.exit('No available iPhone simulator runtime; not claiming UI test passed')
print(sorted(options)[0][2])
