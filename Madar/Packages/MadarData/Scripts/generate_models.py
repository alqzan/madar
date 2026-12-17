#!/usr/bin/env python3
"""Regenerate models and schema from the approved dictionary. Does not change the specification."""
import json, pathlib, sys
# T05 guard: the committed GeneratedModels.swift / GeneratedSchema.swift carry parts this script does not emit yet
# (isLiveRow, the V17/V18 doc comments, the AccountTail/BankReading/UpcomingDue/MushafBookmark backup rows, schema 18).
# Running it unreviewed would delete them, so it refuses to write without --force. After --force, review `git diff` first.
if '--force' not in sys.argv:
    sys.exit('generate_models.py refuses to overwrite the committed models (it is behind them). Pass --force and review the diff.')
base = pathlib.Path(__file__).resolve().parents[1]
spec = base.parents[1] / 'Specification' / 'data-dictionary.json'
p = json.loads(spec.read_text())
for f in ['data-dictionary.json', 'settings-schema.json']:
    (base / 'Sources/MadarData/Resources' / f).write_bytes((spec.parent / f).read_bytes())
# Fields added after rows already exist (undo receipts, backups) decode when the key is missing.
tolerantOptional = {('Trip', 'journeyID'), ('HabitPolicy', 'intervalDays'), ('HabitEvent', 'entryID'), ('PrayerLog', 'fridayKind'), ('Account', 'last4'), ('EnvelopePlan', 'startDayKey'), ('ZakatProfile', 'silverPricePerGramMinor'), ('ZakatProfile', 'silverPriceSetAt'), ('EnvelopePlan', 'repaymentTotalMinor'), ('EnvelopePlan', 'repaymentPaychecks'), ('Obligation', 'repeatEvery'), ('Obligation', 'repeatUnit'), ('Obligation', 'firstDueDayKey'), ('MoneyTransaction', 'budgetIgnoreReason'), ('MoneyTransaction', 'categorySource'), ('Entry', 'tags'), ('Reconciliation', 'obligationID'), ('Category', 'preferredCardID'), ('Media', 'title'), ('Media', 'voiceTone'), ('Media', 'audioLevelsJSON'), ('Niyya', 'weeklyReview'), ('Niyya', 'monthlyReview')}
tolerantDefaulted = {('UpcomingDay', 'countUpAfter'), ('Account', 'tracked'), ('Card', 'kind'), ('EnvelopePlan', 'period'), ('ZakatProfile', 'nisabBasis'), ('ZakatProfile', 'nisabSilverMg')}
def default(f):
 t=f['type'];d=f.get('default')
 if t.endswith('?'):return 'nil'
 if d in ['UUID()','Date()','Data()']:return d
 if d is None: return '[]' if t.startswith('[') else {'String':'""','Bool':'false','Double':'0','Int':'0','Data':'Data()','Date':'Date()','UUID':'UUID()'}.get(t,'nil')
 return json.dumps(d,ensure_ascii=False)
schema_version = p['storeSchemaVersion']
code=['import Foundation','import SwiftData',f'// Generated from Specification/data-dictionary.json (schema V{schema_version}). UUID foreign keys intentionally avoid ownership relationships.','@MainActor public protocol MadarRecordModel: PersistentModel { var id: UUID { get set }; func record() throws -> DataRecord; func apply(_ record: DataRecord) throws }']
for m in p['models']:
 fs=p['commonFields']+m['fields'];name=m['name']
 code += ['@Model public final class '+name+' {']
 for f in fs:
  code += [('    @Attribute(.externalStorage) ' if name=='Media' and f['name']=='data' else '    ')+f'public var {f["name"]}: {f["type"]} = {default(f)}']
 code += ['    public init() {}','}',f'extension {name}: MadarRecordModel {{','    nonisolated public func record() throws -> DataRecord {',f'        try DataRecord(model: "{name}", fields: [']
 code += [f'            "{f["name"]}": JSONValue.encode({f["name"]}),' for f in fs]
 code += ['        ])','    }','    public func apply(_ record: DataRecord) throws {']
 code += [(f'        {f["name"]} = try record.fields["{f["name"]}"]?.decode({f["type"]}.self)' if (name, f['name']) in tolerantOptional else f'        {f["name"]} = try record.fields["{f["name"]}"]?.decode({f["type"]}.self) ?? {default(f)}' if (name, f['name']) in tolerantDefaulted else f'        {f["name"]} = try record.decode("{f["name"]}", as: {f["type"]}.self)') for f in fs]
 code += ['    }','}']
(base/'Sources/MadarData/GeneratedModels.swift').write_text('\n'.join(code)+'\n')
code=['import Foundation','import SwiftData','public enum MadarSchema: VersionedSchema {', f'    public static let versionIdentifier = Schema.Version({schema_version}, 0, 0)', '    public static var models: [any PersistentModel.Type] { syncedTypes + deviceTypes }', f'    public static let version = {schema_version}', '    public static let syncedTypes: [any PersistentModel.Type] = ['+', '.join(m['name']+'.self' for m in p['models'] if m['config']=='synced')+']','    public static let deviceTypes: [any PersistentModel.Type] = ['+', '.join(m['name']+'.self' for m in p['models'] if m['config']=='deviceOnly')+']','    public static let syncedNames: [String] = '+json.dumps([m['name'] for m in p['models'] if m['config']=='synced']),'    public static var schema: Schema { Schema(versionedSchema: Self.self) }','}','@MainActor public enum RecordBridge {','    nonisolated public static func all(_ context: ModelContext, syncedOnly: Bool = true) throws -> [DataRecord] {','        var rows: [DataRecord] = []']
for m in p['models']:
 line=f'rows += try context.fetch(FetchDescriptor<{m["name"]}>()).map {{ try $0.record() }}'
 code += [('        '+line) if m['config']=='synced' else '        if !syncedOnly { '+line+' }']
code += ['        return rows','    }','    public static func upsert(_ record: DataRecord, in context: ModelContext) throws {','        switch record.model {']
for m in p['models']:
 name=m['name'];code += [f'        case "{name}":',f'            let rows = try context.fetch(FetchDescriptor<{name}>())',f'            let row = rows.first {{ $0.id == record.id && $0.mergedInto?.uuidString == record.fields["mergedInto"]?.string }} ?? {name}()', '            if row.modelContext == nil { context.insert(row) }','            try row.apply(record)']
code += ['        default: throw DataError.unknownModel(record.model)','        }','    }','}']
(base/'Sources/MadarData/GeneratedSchema.swift').write_text('\n'.join(code)+'\n')

text = (base/'Sources/MadarData/GeneratedSchema.swift').read_text()
instance_lines = ['    public static func instances(_ context: ModelContext) throws -> [any MadarRecordModel] {', '        var result: [any MadarRecordModel] = []']
for model in p['models']:
    if model['config'] == 'synced': instance_lines.append('        result += try context.fetch(FetchDescriptor<' + model['name'] + '>())')
instance_lines += ['        return result', '    }']
text = text.replace('    public static func upsert(', '\n'.join(instance_lines) + '\n    public static func upsert(')
(base/'Sources/MadarData/GeneratedSchema.swift').write_text(text)

text = (base/'Sources/MadarData/GeneratedSchema.swift').read_text()
insert_lines = ['    public static func insert(_ record: DataRecord, in context: ModelContext) throws {', '        switch record.model {']
for model in p['models']:
    insert_lines += ['        case "' + model['name'] + '":', '            let row = ' + model['name'] + '(); context.insert(row); try row.apply(record)']
insert_lines += ['        default: throw DataError.unknownModel(record.model)', '        }', '    }']
text = text.replace('    public static func upsert(', '\n'.join(insert_lines) + '\n    public static func upsert(')
device_lines = ['    public static func deviceRecords(_ context: ModelContext) throws -> [DataRecord] {', '        var rows: [DataRecord] = []']
for model in p['models']:
    if model['config'] == 'deviceOnly': device_lines.append('        rows += try context.fetch(FetchDescriptor<' + model['name'] + '>()).map { try $0.record() }')
device_lines += ['        return rows', '    }']
text = text.replace('    public static func instances(', '\n'.join(device_lines) + '\n    public static func instances(')
(base/'Sources/MadarData/GeneratedSchema.swift').write_text(text)
