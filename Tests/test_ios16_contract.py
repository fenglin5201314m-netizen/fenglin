from pathlib import Path
import json,re
ROOT=Path(__file__).resolve().parents[1]
checks=0

def require(condition,reason):
 global checks
 assert condition,reason
 checks+=1

project=(ROOT/'project.yml').read_text()
require('iOS: "16.0"' in project,'deploymentTarget must be iOS16')
require('IPHONEOS_DEPLOYMENT_TARGET: "16.0"' in project,'build setting must match')
appfiles=list((ROOT/'LocalAgent/App').glob('*.swift'))
for path in appfiles:
 source='\n'.join(line for line in path.read_text().splitlines() if not line.lstrip().startswith('//'))
 require('ContentUnavailableView(' not in source and 'ContentUnavailableView {' not in source,path.name+' contains iOS17 empty state')
 require('.topBarLeading' not in source and '.topBarTrailing' not in source,path.name+' contains iOS17 toolbar placement')
 require(not re.search(r'\.onChange\([^\n]+\)\s*\{\s*_,',source),path.name+' contains two-argument iOS17 onChange')
 require(not re.search(r'Button\("[^\n]+systemImage:',source),path.name+' contains iOS17 Button initializer')
root=(ROOT/'LocalAgent/App/LocalAgentApp.swift').read_text()
require('TabView {' not in root,'old four-tab layout must be removed')
require('routePendingApproval' in root and 'store.denyPending()' in root,'trusted approval route and denial retained')
store=(ROOT/'Core/AgentStore.swift').read_text()
require('ConversationArchive' in store and 'selectSession' in store,'real local sessions wired')
require('stopReply' in store and 'responseTask?.cancel()' in store,'reply cancellation wired')
require('archiveWritable = false' in store,'bad history must not overwrite source')
require('func approvePending(requestID: UUID, workspaceID: UUID)' in store,'explicit approval identities')
require('try SafeFileIO.commit' not in store,'unqualified original transaction must not execute')
safety=(ROOT/'Core/ReleaseSafety.swift').read_text()
require('originalCommitsQualified = false' in safety,'original file writes remain disabled')
require('isolatedGuestQualified = false' in safety,'unqualified guest remains disabled')
proto=(ROOT/'Core/CodexProtocol.swift').read_text()
require('runtimeIntegrationAvailable = false' in proto,'protocol foundation not engine integration')
require('CodexLineDecoder' in proto and 'maximumLineBytes' in proto,'bounded protocol decoder')
require('case readOnly = "read-only"' in proto,'safe protocol default')
print(json.dumps({'status':'PASS','checks':checks,'scope':'Source contracts only, NOT UIKit runtime or Apple SDK type checking'},indent=2))
