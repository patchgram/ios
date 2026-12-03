from pathlib import Path
import subprocess, tempfile, platform, plistlib, os
root = Path(__file__).resolve().parents[2]
output = Path(tempfile.mkdtemp(prefix='wallet-gift-glass-uikit-'))
app = output / 'Probe.app'
app.mkdir()
(app / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier':'cc.patchgram.walletgiftglassprobe','CFBundleExecutable':'Probe','CFBundleName':'Gift Glass Probe','CFBundleVersion':'1','CFBundleShortVersionString':'1.0','CFBundlePackageType':'APPL','MinimumOSVersion':'15.0','UIDeviceFamily':[1,2],'UILaunchScreen':{},'UIApplicationSceneManifest':{'UIApplicationSupportsMultipleScenes':False,'UISceneConfigurations':{'UIWindowSceneSessionRoleApplication':[{'UISceneConfigurationName':'Default','UISceneDelegateClassName':'Probe.SceneDelegate'}]}}}))
env = dict(os.environ)
env.pop('SDKROOT', None)
sdk = subprocess.check_output(['xcrun','--sdk','iphonesimulator','--show-sdk-path'],text=True,env=env).strip()
source = root / 'submodules/TelegramUI/Components/Wallet/WalletCardComponent/Sources/WalletGiftChipGlassView.swift'
subprocess.run(['xcrun','swiftc','-sdk',sdk,'-target',f'{platform.machine()}-apple-ios15.0-simulator',str(source),str(Path(__file__).with_name('Probe.swift')),'-module-name','Probe','-o',str(app/'Probe')],check=True,env=env)
subprocess.run(['codesign','--force','--sign','-',str(app)],check=True)
print(app)
