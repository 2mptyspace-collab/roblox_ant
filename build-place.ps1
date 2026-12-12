$root = 'C:\Users\cdm\.gemini\antigravity\scratch\ant-queen-empire'
function Read-Cdata($relPath) {
    $text = [System.IO.File]::ReadAllText((Join-Path $root $relPath), [System.Text.Encoding]::UTF8)
    return $text.Replace(']]>', ']]]]><![CDATA[>')
}
$config = Read-Cdata 'src\ReplicatedStorage\AntShared\AntConfig.luau'
$worldBuilder = Read-Cdata 'src\ServerScriptService\WorldBuilder.luau'
$colonyServer = Read-Cdata 'src\ServerScriptService\ColonyServer.server.luau'
$antClient = Read-Cdata 'src\StarterPlayer\StarterPlayerScripts\AntClient.client.luau'

$xml = @"
<roblox xmlns:xmime="http://www.w3.org/2005/05/xmlmime" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:noNamespaceSchemaLocation="http://www.roblox.com/roblox.xsd" version="4">
	<External>null</External>
	<External>nil</External>
	<Item class="Workspace" referent="RBX0">
		<Properties>
			<string name="Name">Workspace</string>
		</Properties>
	</Item>
	<Item class="ReplicatedStorage" referent="RBX1">
		<Properties>
			<string name="Name">ReplicatedStorage</string>
		</Properties>
		<Item class="Folder" referent="RBX2">
			<Properties>
				<string name="Name">AntShared</string>
			</Properties>
			<Item class="ModuleScript" referent="RBX3">
				<Properties>
					<string name="Name">AntConfig</string>
					<ProtectedString name="Source"><![CDATA[$config]]></ProtectedString>
				</Properties>
			</Item>
		</Item>
	</Item>
	<Item class="ServerScriptService" referent="RBX4">
		<Properties>
			<string name="Name">ServerScriptService</string>
		</Properties>
		<Item class="ModuleScript" referent="RBX5">
			<Properties>
				<string name="Name">WorldBuilder</string>
				<ProtectedString name="Source"><![CDATA[$worldBuilder]]></ProtectedString>
			</Properties>
		</Item>
		<Item class="Script" referent="RBX6">
			<Properties>
				<string name="Name">ColonyServer</string>
				<ProtectedString name="Source"><![CDATA[$colonyServer]]></ProtectedString>
			</Properties>
		</Item>
	</Item>
	<Item class="StarterPlayer" referent="RBX7">
		<Properties>
			<string name="Name">StarterPlayer</string>
		</Properties>
		<Item class="StarterPlayerScripts" referent="RBX8">
			<Properties>
				<string name="Name">StarterPlayerScripts</string>
			</Properties>
			<Item class="LocalScript" referent="RBX9">
				<Properties>
					<string name="Name">AntClient</string>
					<ProtectedString name="Source"><![CDATA[$antClient]]></ProtectedString>
				</Properties>
			</Item>
		</Item>
	</Item>
</roblox>
"@

$outPath = Join-Path $root 'AntQueenEmpire.rbxlx'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($outPath, $xml, $utf8NoBom)
[xml]$check = [System.IO.File]::ReadAllText($outPath, $utf8NoBom)
Write-Output "OK: $outPath ($((Get-Item $outPath).Length) bytes)"
