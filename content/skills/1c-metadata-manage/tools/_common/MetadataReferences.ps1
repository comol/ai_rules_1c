# MetadataReferences.ps1 — Shared 1C metadata type maps, reference scanner/rewriter,
# XML serialization, and Configuration.xml ChildObjects helpers.
#
# Dot-sourced by 1c-meta-remove, 1c-meta-copy, and 1c-meta-rename so reference
# detection, derived-type tables, and Configuration.xml inspection stay in one place.
#
# All functions use the -1C* prefix so they never collide with vendored-drift
# families from upstream cc-1c-skills. All helpers are declared before use.

function Get-1CMetaTypeMaps {
	$typePluralMap = @{
		"Catalog"                    = "Catalogs"
		"Document"                   = "Documents"
		"Enum"                       = "Enums"
		"Constant"                   = "Constants"
		"InformationRegister"        = "InformationRegisters"
		"AccumulationRegister"       = "AccumulationRegisters"
		"AccountingRegister"         = "AccountingRegisters"
		"CalculationRegister"        = "CalculationRegisters"
		"ChartOfAccounts"            = "ChartsOfAccounts"
		"ChartOfCharacteristicTypes" = "ChartsOfCharacteristicTypes"
		"ChartOfCalculationTypes"    = "ChartsOfCalculationTypes"
		"BusinessProcess"            = "BusinessProcesses"
		"Task"                       = "Tasks"
		"ExchangePlan"               = "ExchangePlans"
		"DocumentJournal"            = "DocumentJournals"
		"DocumentNumerator"          = "DocumentNumerators"
		"Report"                     = "Reports"
		"DataProcessor"              = "DataProcessors"
		"CommonModule"               = "CommonModules"
		"ScheduledJob"               = "ScheduledJobs"
		"EventSubscription"          = "EventSubscriptions"
		"HTTPService"                = "HTTPServices"
		"WebService"                 = "WebServices"
		"DefinedType"                = "DefinedTypes"
		"Role"                       = "Roles"
		"Subsystem"                  = "Subsystems"
		"CommonForm"                 = "CommonForms"
		"CommonTemplate"             = "CommonTemplates"
		"CommonPicture"              = "CommonPictures"
		"CommonAttribute"            = "CommonAttributes"
		"CommonCommand"              = "CommonCommands"
		"CommandGroup"               = "CommandGroups"
		"SessionParameter"           = "SessionParameters"
		"FunctionalOption"           = "FunctionalOptions"
		"FunctionalOptionsParameter" = "FunctionalOptionsParameters"
		"Sequence"                   = "Sequences"
		"FilterCriterion"            = "FilterCriteria"
		"SettingsStorage"            = "SettingsStorages"
		"XDTOPackage"                = "XDTOPackages"
		"WSReference"                = "WSReferences"
		"StyleItem"                  = "StyleItems"
		"Style"                      = "Styles"
		"Language"                   = "Languages"
		"ExternalDataSource"         = "ExternalDataSources"
		"Bot"                        = "Bots"
		"PaletteColor"               = "PaletteColors"
		"IntegrationService"         = "IntegrationServices"
	}

	$typeDerivedPrefixes = @{
		"Catalog"                    = @("CatalogRef","CatalogObject","CatalogManager","CatalogSelection","CatalogList","CatalogTabularSection","CatalogTabularSectionRow")
		"Document"                   = @("DocumentRef","DocumentObject","DocumentManager","DocumentSelection","DocumentList","DocumentTabularSection","DocumentTabularSectionRow")
		"Enum"                       = @("EnumRef","EnumManager","EnumList")
		"Constant"                   = @("ConstantManager","ConstantValueManager","ConstantValueKey")
		"InformationRegister"        = @("InformationRegisterRecord","InformationRegisterManager","InformationRegisterSelection","InformationRegisterList","InformationRegisterRecordSet","InformationRegisterRecordKey","InformationRegisterRecordManager")
		"AccumulationRegister"       = @("AccumulationRegisterRecord","AccumulationRegisterManager","AccumulationRegisterSelection","AccumulationRegisterList","AccumulationRegisterRecordSet","AccumulationRegisterRecordKey")
		"AccountingRegister"         = @("AccountingRegisterRecord","AccountingRegisterManager","AccountingRegisterSelection","AccountingRegisterList","AccountingRegisterRecordSet","AccountingRegisterRecordKey","AccountingRegisterExtDimensions")
		"CalculationRegister"        = @("CalculationRegisterRecord","CalculationRegisterManager","CalculationRegisterSelection","CalculationRegisterList","CalculationRegisterRecordSet","CalculationRegisterRecordKey","RecalculationsManager","RecalculationRecord","RecalculationRecordSet","RecalculationManager")
		"ChartOfAccounts"            = @("ChartOfAccountsRef","ChartOfAccountsObject","ChartOfAccountsManager","ChartOfAccountsSelection","ChartOfAccountsList","ChartOfAccountsExtDimensionTypes","ChartOfAccountsExtDimensionTypesRow","ChartOfAccountsTabularSection","ChartOfAccountsTabularSectionRow")
		"ChartOfCharacteristicTypes" = @("ChartOfCharacteristicTypesRef","ChartOfCharacteristicTypesObject","ChartOfCharacteristicTypesManager","ChartOfCharacteristicTypesSelection","ChartOfCharacteristicTypesList","Characteristic","ChartOfCharacteristicTypesTabularSection","ChartOfCharacteristicTypesTabularSectionRow")
		"ChartOfCalculationTypes"    = @("ChartOfCalculationTypesRef","ChartOfCalculationTypesObject","ChartOfCalculationTypesManager","ChartOfCalculationTypesSelection","ChartOfCalculationTypesList","DisplacingCalculationTypes","DisplacingCalculationTypesRow","BaseCalculationTypes","BaseCalculationTypesRow","LeadingCalculationTypes","LeadingCalculationTypesRow","ChartOfCalculationTypesTabularSection","ChartOfCalculationTypesTabularSectionRow")
		"BusinessProcess"            = @("BusinessProcessRef","BusinessProcessObject","BusinessProcessManager","BusinessProcessSelection","BusinessProcessList","BusinessProcessRoutePointRef","BusinessProcessTabularSection","BusinessProcessTabularSectionRow")
		"Task"                       = @("TaskRef","TaskObject","TaskManager","TaskSelection","TaskList","TaskTabularSection","TaskTabularSectionRow")
		"ExchangePlan"               = @("ExchangePlanRef","ExchangePlanObject","ExchangePlanManager","ExchangePlanSelection","ExchangePlanList","ExchangePlanTabularSection","ExchangePlanTabularSectionRow")
		"DocumentJournal"            = @("DocumentJournalManager","DocumentJournalSelection","DocumentJournalList")
		"Report"                     = @("ReportObject","ReportManager","ReportTabularSection","ReportTabularSectionRow")
		"DataProcessor"              = @("DataProcessorObject","DataProcessorManager","DataProcessorTabularSection","DataProcessorTabularSectionRow")
		"DefinedType"                = @("DefinedType")
		"Sequence"                   = @("SequenceRecord","SequenceManager","SequenceRecordSet")
		"FilterCriterion"            = @("FilterCriterionManager","FilterCriterionList")
		"SettingsStorage"            = @("SettingsStorageManager")
		"WSReference"                = @("WSReferenceManager")
		"ExternalDataSource"         = @(
			"ExternalDataSourceManager","ExternalDataSourceTablesManager","ExternalDataSourceCubesManager",
			"ExternalDataSourceTableManager","ExternalDataSourceTableObject","ExternalDataSourceTableRef",
			"ExternalDataSourceTableList","ExternalDataSourceTableRecord","ExternalDataSourceTableRecordSet",
			"ExternalDataSourceTableRecordKey","ExternalDataSourceTableRecordManager",
			"ExternalDataSourceCubeManager","ExternalDataSourceCubeRecordSet",
			"ExternalDataSourceCubeDimensionTableManager","ExternalDataSourceCubeDimensionTableObject",
			"ExternalDataSourceCubeDimensionTableRef","ExternalDataSourceCubeDimensionTableList",
			"ExternalDataSourceCubeDimensionTableRecord","ExternalDataSourceCubeDimensionTableRecordSet",
			"ExternalDataSourceCubeDimensionTableRecordKey","ExternalDataSourceCubeDimensionTableRecordManager"
		)
	}

	$typeRuDerivedPrefixes = @{
		"Catalog"                    = @("СправочникСсылка","СправочникОбъект","СправочникМенеджер","СправочникВыборка","СправочникСписок","СправочникТабличнаяЧасть","СправочникСтрокаТабличнойЧасти")
		"Document"                   = @("ДокументСсылка","ДокументОбъект","ДокументМенеджер","ДокументВыборка","ДокументСписок","ДокументТабличнаяЧасть","ДокументСтрокаТабличнойЧасти")
		"Enum"                       = @("ПеречислениеСсылка","ПеречислениеМенеджер","ПеречислениеСписок")
		"Constant"                   = @("КонстантаМенеджер","КонстантаМенеджерЗначения","КонстантаКлючЗначения")
		"InformationRegister"        = @("РегистрСведенийЗапись","РегистрСведенийМенеджер","РегистрСведенийВыборка","РегистрСведенийСписок","РегистрСведенийНаборЗаписей","РегистрСведенийКлючЗаписи","РегистрСведенийМенеджерЗаписи")
		"AccumulationRegister"       = @("РегистрНакопленияЗапись","РегистрНакопленияМенеджер","РегистрНакопленияВыборка","РегистрНакопленияСписок","РегистрНакопленияНаборЗаписей","РегистрНакопленияКлючЗаписи")
		"AccountingRegister"         = @("РегистрБухгалтерииЗапись","РегистрБухгалтерииМенеджер","РегистрБухгалтерииВыборка","РегистрБухгалтерииСписок","РегистрБухгалтерииНаборЗаписей","РегистрБухгалтерииКлючЗаписи","РегистрБухгалтерииСубконто")
		"CalculationRegister"        = @("РегистрРасчетаЗапись","РегистрРасчетаМенеджер","РегистрРасчетаВыборка","РегистрРасчетаСписок","РегистрРасчетаНаборЗаписей","РегистрРасчетаКлючЗаписи","ПерерасчетыМенеджер","ПерерасчетЗапись","ПерерасчетНаборЗаписей","ПерерасчетМенеджер")
		"ChartOfAccounts"            = @("ПланСчетовСсылка","ПланСчетовОбъект","ПланСчетовМенеджер","ПланСчетовВыборка","ПланСчетовСписок","ВидыСубконтоПланаСчетов","СтрокаВидовСубконтоПланаСчетов","ПланСчетовТабличнаяЧасть","ПланСчетовСтрокаТабличнойЧасти")
		"ChartOfCharacteristicTypes" = @("ПланВидовХарактеристикСсылка","ПланВидовХарактеристикОбъект","ПланВидовХарактеристикМенеджер","ПланВидовХарактеристикВыборка","ПланВидовХарактеристикСписок","Характеристика","ПланВидовХарактеристикТабличнаяЧасть","ПланВидовХарактеристикСтрокаТабличнойЧасти")
		"ChartOfCalculationTypes"    = @("ПланВидовРасчетаСсылка","ПланВидовРасчетаОбъект","ПланВидовРасчетаМенеджер","ПланВидовРасчетаВыборка","ПланВидовРасчетаСписок","ПланВидовРасчетаТабличнаяЧасть","ПланВидовРасчетаСтрокаТабличнойЧасти")
		"BusinessProcess"            = @("БизнесПроцессСсылка","БизнесПроцессОбъект","БизнесПроцессМенеджер","БизнесПроцессВыборка","БизнесПроцессСписок","ТочкаМаршрутаБизнесПроцессаСсылка","БизнесПроцессТабличнаяЧасть","БизнесПроцессСтрокаТабличнойЧасти")
		"Task"                       = @("ЗадачаСсылка","ЗадачаОбъект","ЗадачаМенеджер","ЗадачаВыборка","ЗадачаСписок","ЗадачаТабличнаяЧасть","ЗадачаСтрокаТабличнойЧасти")
		"ExchangePlan"               = @("ПланОбменаСсылка","ПланОбменаОбъект","ПланОбменаМенеджер","ПланОбменаВыборка","ПланОбменаСписок","ПланОбменаТабличнаяЧасть","ПланОбменаСтрокаТабличнойЧасти")
		"DocumentJournal"            = @("ЖурналДокументовМенеджер","ЖурналДокументовВыборка","ЖурналДокументовСписок")
		"Report"                     = @("ОтчетОбъект","ОтчетМенеджер","ОтчетТабличнаяЧасть","ОтчетСтрокаТабличнойЧасти")
		"DataProcessor"              = @("ОбработкаОбъект","ОбработкаМенеджер","ОбработкаТабличнаяЧасть","ОбработкаСтрокаТабличнойЧасти")
		"Sequence"                   = @("ПоследовательностьЗапись","ПоследовательностьМенеджер","ПоследовательностьНаборЗаписей")
		"FilterCriterion"            = @("КритерийОтбораМенеджер","КритерийОтбораСписок")
		"SettingsStorage"            = @("ХранилищеНастроекМенеджер")
		"ExternalDataSource"         = @(
			"ВнешнийИсточникДанныхМенеджер","ВнешнийИсточникДанныхМенеджерТаблиц","ВнешнийИсточникДанныхМенеджерКубов",
			"ВнешнийИсточникДанныхТаблицаМенеджер","ВнешнийИсточникДанныхТаблицаОбъект","ВнешнийИсточникДанныхТаблицаСсылка",
			"ВнешнийИсточникДанныхТаблицаСписок","ВнешнийИсточникДанныхТаблицаЗапись","ВнешнийИсточникДанныхТаблицаНаборЗаписей",
			"ВнешнийИсточникДанныхТаблицаКлючЗаписи","ВнешнийИсточникДанныхТаблицаМенеджерЗаписи"
		)
	}

	$typeRuManager = @{
		"Catalog"                    = "Справочники"
		"Document"                   = "Документы"
		"Enum"                       = "Перечисления"
		"Constant"                   = "Константы"
		"InformationRegister"        = "РегистрыСведений"
		"AccumulationRegister"       = "РегистрыНакопления"
		"AccountingRegister"         = "РегистрыБухгалтерии"
		"CalculationRegister"        = "РегистрыРасчета"
		"ChartOfAccounts"            = "ПланыСчетов"
		"ChartOfCharacteristicTypes" = "ПланыВидовХарактеристик"
		"ChartOfCalculationTypes"    = "ПланыВидовРасчета"
		"BusinessProcess"            = "БизнесПроцессы"
		"Task"                       = "Задачи"
		"ExchangePlan"               = "ПланыОбмена"
		"Report"                     = "Отчеты"
		"DataProcessor"              = "Обработки"
		"DocumentJournal"            = "ЖурналыДокументов"
		"DocumentNumerator"          = "НумераторыДокументов"
		"CommonModule"               = "ОбщиеМодули"
		"ScheduledJob"               = "РегламентныеЗадания"
		"EventSubscription"          = "ПодпискиНаСобытия"
		"HTTPService"                = "HTTPСервисы"
		"WebService"                 = "WebСервисы"
		"DefinedType"                = "ОпределяемыеТипы"
		"Role"                       = "Роли"
		"Subsystem"                  = "Подсистемы"
		"CommonForm"                 = "ОбщиеФормы"
		"CommonTemplate"             = "ОбщиеМакеты"
		"CommonPicture"              = "ОбщиеКартинки"
		"CommonAttribute"            = "ОбщиеРеквизиты"
		"CommonCommand"              = "ОбщиеКоманды"
		"CommandGroup"               = "ГруппыКоманд"
		"SessionParameter"           = "ПараметрыСеанса"
		"FunctionalOption"           = "ФункциональныеОпции"
		"FunctionalOptionsParameter" = "ПараметрыФункциональныхОпций"
		"Sequence"                   = "Последовательности"
		"FilterCriterion"            = "КритерииОтбора"
		"SettingsStorage"            = "ХранилищаНастроек"
		"XDTOPackage"                = "ПакетыXDTO"
		"WSReference"                = "WSСсылки"
		"StyleItem"                  = "ЭлементыСтиля"
		"Style"                      = "Стили"
		"Language"                   = "Языки"
		"ExternalDataSource"         = "ВнешниеИсточникиДанных"
		"Bot"                        = "Боты"
		"PaletteColor"               = "ЦветаПалитры"
		"IntegrationService"         = "СервисыИнтеграции"
	}

	$typeRuSingular = @{
		"Catalog"                    = "Справочник"
		"Document"                   = "Документ"
		"Enum"                       = "Перечисление"
		"Constant"                   = "Константа"
		"InformationRegister"        = "РегистрСведений"
		"AccumulationRegister"       = "РегистрНакопления"
		"AccountingRegister"         = "РегистрБухгалтерии"
		"CalculationRegister"        = "РегистрРасчета"
		"ChartOfAccounts"            = "ПланСчетов"
		"ChartOfCharacteristicTypes" = "ПланВидовХарактеристик"
		"ChartOfCalculationTypes"    = "ПланВидовРасчета"
		"BusinessProcess"            = "БизнесПроцесс"
		"Task"                       = "Задача"
		"ExchangePlan"               = "ПланОбмена"
		"Report"                     = "Отчет"
		"DataProcessor"              = "Обработка"
		"DocumentJournal"            = "ЖурналДокументов"
		"DocumentNumerator"          = "НумераторДокументов"
		"CommonModule"               = "ОбщийМодуль"
		"ScheduledJob"               = "РегламентноеЗадание"
		"EventSubscription"          = "ПодпискаНаСобытие"
		"HTTPService"                = "HTTPСервис"
		"WebService"                 = "WebСервис"
		"DefinedType"                = "ОпределяемыйТип"
		"Role"                       = "Роль"
		"Subsystem"                  = "Подсистема"
		"CommonForm"                 = "ОбщаяФорма"
		"CommonTemplate"             = "ОбщийМакет"
		"CommonPicture"              = "ОбщаяКартинка"
		"CommonAttribute"            = "ОбщийРеквизит"
		"CommonCommand"              = "ОбщаяКоманда"
		"CommandGroup"               = "ГруппаКоманд"
		"SessionParameter"           = "ПараметрСеанса"
		"FunctionalOption"           = "ФункциональнаяОпция"
		"FunctionalOptionsParameter" = "ПараметрФункциональныхОпций"
		"Sequence"                   = "Последовательность"
		"FilterCriterion"            = "КритерийОтбора"
		"SettingsStorage"            = "ХранилищеНастроек"
		"XDTOPackage"                = "ПакетXDTO"
		"WSReference"                = "WSСсылка"
		"StyleItem"                  = "ЭлементСтиля"
		"Style"                      = "Стиль"
		"Language"                   = "Язык"
		"ExternalDataSource"         = "ВнешнийИсточникДанных"
		"Bot"                        = "Бот"
		"PaletteColor"               = "ЦветПалитры"
		"IntegrationService"         = "СервисИнтеграции"
	}

	# Case-insensitive map from English/Russian singular or plural kind names -> canonical English kind
	$kindAliasMap = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase)
	foreach ($k in $typePluralMap.Keys) {
		$kindAliasMap[$k] = $k
		$kindAliasMap[$typePluralMap[$k]] = $k
	}
	foreach ($k in $typeRuSingular.Keys) {
		$kindAliasMap[$typeRuSingular[$k]] = $k
	}
	foreach ($k in $typeRuManager.Keys) {
		$kindAliasMap[$typeRuManager[$k]] = $k
	}
	$kindAliasMap['Отчёт'] = 'Report'
	$kindAliasMap['ПланВидовРасчёта'] = 'ChartOfCalculationTypes'
	$kindAliasMap['РегистрРасчёта'] = 'CalculationRegister'

	$pluralToTypeMap = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase)
	foreach ($k in $typePluralMap.Keys) {
		$pluralToTypeMap[$typePluralMap[$k]] = $k
	}

	$childObjectOrder = @(
		"Language","Subsystem","StyleItem","Style",
		"CommonPicture","SessionParameter","Role","CommonTemplate",
		"FilterCriterion","CommonModule","CommonAttribute","ExchangePlan",
		"XDTOPackage","WebService","HTTPService","WSReference",
		"EventSubscription","ScheduledJob","SettingsStorage","FunctionalOption",
		"FunctionalOptionsParameter","DefinedType","Bot","PaletteColor","CommonCommand","CommandGroup",
		"Constant","CommonForm","Catalog","Document",
		"DocumentNumerator","Sequence","DocumentJournal","Enum",
		"Report","DataProcessor","InformationRegister","AccumulationRegister",
		"ChartOfCharacteristicTypes","ChartOfAccounts","AccountingRegister",
		"ChartOfCalculationTypes","CalculationRegister",
		"BusinessProcess","Task","ExternalDataSource","IntegrationService"
	)

	$nonRefConfigProps = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
	foreach ($p in @(
		"Name","Synonym","Comment","Caption","ShortCaption","NamePrefix","Vendor","Version",
		"BriefInformation","DetailedInformation","Copyright",
		"UpdateCatalogAddress","VendorInformationAddress","ConfigurationInformationAddress",
		"ScriptVariant","DefaultRunMode","UsePurposes","IncludeHelpInContents",
		"UseManagedFormInOrdinaryApplication","UseOrdinaryFormInManagedApplication",
		"ConfigurationExtensionCompatibilityMode","ConfigurationExtensionPurpose",
		"KeepMappingToExtendedConfigurationObjectsByIDs","ObjectBelonging",
		"RequiredMobileApplicationPermissions","UsedMobileApplicationFunctionalities",
		"MobileApplicationURLs","AllowedIncomingShareRequestTypes",
		"MainClientApplicationWindowMode","MainClientApplicationWindowInterfaceVariant",
		"ClientApplicationTheme","ClientApplicationWindowsOpenVariant",
		"DataLockControlMode","ObjectAutonumerationMode",
		"ModalityUseMode","SynchronousPlatformExtensionAndAddInCallUseMode",
		"InterfaceCompatibilityMode","Version85InterfaceMigrationMode",
		"DatabaseTablespacesUseMode","CompatibilityMode",
		"MobileApplicationFunctionalities","TextToSpeech"
	)) { [void]$nonRefConfigProps.Add($p) }

	$descriptiveXmlTags = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
	foreach ($t in @(
		"Synonym","Comment","ToolTip","Explanation","Title",
		"BriefInformation","DetailedInformation","Copyright",
		"ObjectPresentation","ExtendedObjectPresentation",
		"ListPresentation","ExtendedListPresentation",
		"RecordPresentation","ExtendedRecordPresentation",
		"UpdateCatalogAddress","VendorInformationAddress","ConfigurationInformationAddress",
		"Namespace","RootURL","URL"
	)) { [void]$descriptiveXmlTags.Add($t) }

	return [pscustomobject]@{
		TypePluralMap         = $typePluralMap
		PluralToTypeMap       = $pluralToTypeMap
		KindAliasMap          = $kindAliasMap
		TypeDerivedPrefixes   = $typeDerivedPrefixes
		TypeRuDerivedPrefixes = $typeRuDerivedPrefixes
		TypeRuManager         = $typeRuManager
		TypeRuSingular        = $typeRuSingular
		ChildObjectOrder      = $childObjectOrder
		NonRefConfigProps     = $nonRefConfigProps
		DescriptiveXmlTags    = $descriptiveXmlTags
	}
}

function Test-1CIdentifier {
	param([string]$Name)
	if (-not $Name) { return $false }
	if ($Name -cnotmatch '\A[A-Za-z_А-яЁё][0-9A-Za-z_А-яЁё]{0,127}\z') { return $false }
	if ($Name -match '\A(?i)(con|prn|aux|nul|com[1-9]|lpt[1-9])\z') { return $false }
	return $true
}

function Split-1CCamelCaseToSynonym {
	param([string]$Name)
	if (-not $Name) { return "" }
	$spaced = $Name -replace '_', ' '
	$spaced = [regex]::Replace($spaced, '(?<=[a-zа-яё0-9])(?=[A-ZА-ЯЁ])', ' ')
	$spaced = [regex]::Replace($spaced, '(?<=[A-ZА-ЯЁ])(?=[A-ZА-ЯЁ][a-zа-яё])', ' ')
	$spaced = ($spaced -replace '\s+', ' ').Trim()
	if ($spaced.Length -le 1) { return $spaced }
	$words = $spaced -split ' '
	$result = New-Object System.Collections.Generic.List[string]
	for ($i = 0; $i -lt $words.Count; $i++) {
		$w = $words[$i]
		if ($i -eq 0) {
			[void]$result.Add($w)
		} elseif ($w.Length -gt 1 -and $w -cmatch '\A[A-ZА-ЯЁ0-9]+\z') {
			# Preserve acronyms (НДС, ИНН, HTTP, API)
			[void]$result.Add($w)
		} else {
			[void]$result.Add($w.ToLowerInvariant())
		}
	}
	return ($result -join ' ')
}

function Resolve-1CMetaTarget {
	param(
		[string]$ConfigDir,
		[string]$Object,
		[string]$ObjectPath
	)

	$maps = Get-1CMetaTypeMaps

	if ($ObjectPath) {
		$p = $ObjectPath
		if (-not [System.IO.Path]::IsPathRooted($p)) {
			$p = Join-Path (Get-Location).ProviderPath $p
		}
		if (Test-Path -LiteralPath $p -PathType Container) {
			$leaf = Split-Path $p -Leaf
			$cand = Join-Path $p "$leaf.xml"
			$sib = Join-Path (Split-Path $p -Parent) "$leaf.xml"
			if (Test-Path -LiteralPath $cand -PathType Leaf) { $p = $cand }
			elseif (Test-Path -LiteralPath $sib -PathType Leaf) { $p = $sib }
			else { throw "Directory given but no $leaf.xml found inside or as sibling: $p" }
		}
		if (-not (Test-Path -LiteralPath $p -PathType Leaf)) {
			$fileName = [System.IO.Path]::GetFileNameWithoutExtension($p)
			$parentDir = Split-Path $p -Parent
			$parentDirName = Split-Path $parentDir -Leaf
			if ($fileName -eq $parentDirName) {
				$cand = Join-Path (Split-Path $parentDir -Parent) "$fileName.xml"
				if (Test-Path -LiteralPath $cand -PathType Leaf) { $p = $cand }
			}
		}
		if (-not (Test-Path -LiteralPath $p -PathType Leaf)) {
			throw "Object XML file not found: $ObjectPath"
		}
		$xmlFull = (Get-Item -LiteralPath $p -Force).FullName
		$typeDir = Split-Path $xmlFull -Parent
		$typeFolder = Split-Path $typeDir -Leaf
		$cfgRoot = Split-Path $typeDir -Parent
		if (-not $maps.PluralToTypeMap.ContainsKey($typeFolder)) {
			throw "Cannot infer metadata type from directory '$typeFolder' for '$xmlFull'. Use -ConfigDir and -Object Type.Name."
		}
		$objType = $maps.PluralToTypeMap[$typeFolder]
		$objName = [System.IO.Path]::GetFileNameWithoutExtension($xmlFull)
		if ($ConfigDir) {
			if (-not [System.IO.Path]::IsPathRooted($ConfigDir)) {
				$ConfigDir = Join-Path (Get-Location).ProviderPath $ConfigDir
			}
			$cfgRoot = (Get-Item -LiteralPath $ConfigDir -Force).FullName.TrimEnd('\', '/')
		}
		$cfgXml = Join-Path $cfgRoot "Configuration.xml"
		if (-not (Test-Path -LiteralPath $cfgXml -PathType Leaf)) {
			throw "Configuration.xml not found in: $cfgRoot"
		}
		return [pscustomobject]@{
			ConfigDir  = $cfgRoot
			ConfigXml  = $cfgXml
			ObjType    = $objType
			ObjName    = $objName
			TypePlural = $maps.TypePluralMap[$objType]
			ObjXml     = $xmlFull
			ObjDir     = Join-Path $typeDir $objName
			TargetRef  = "${objType}.${objName}"
		}
	}

	if (-not $ConfigDir -or -not $Object) {
		throw "Provide either (-ConfigDir and -Object) or -ObjectPath."
	}

	if (-not [System.IO.Path]::IsPathRooted($ConfigDir)) {
		$ConfigDir = Join-Path (Get-Location).ProviderPath $ConfigDir
	}
	if (-not (Test-Path -LiteralPath $ConfigDir -PathType Container)) {
		throw "Config directory not found: $ConfigDir"
	}
	$cfgRoot = (Get-Item -LiteralPath $ConfigDir -Force).FullName.TrimEnd('\', '/')
	$cfgXml = Join-Path $cfgRoot "Configuration.xml"
	if (-not (Test-Path -LiteralPath $cfgXml -PathType Leaf)) {
		throw "Configuration.xml not found in: $cfgRoot"
	}

	$parts = $Object -split '\.', 2
	if ($parts.Count -ne 2 -or -not $parts[0] -or -not $parts[1] -or $parts[1].Contains('.')) {
		throw "Invalid object format '$Object'. Expected: Type.Name (e.g. Catalog.Товары or Документ.Заказ)."
	}
	$rawKind = $parts[0].Trim()
	$objName = $parts[1].Trim()
	if (-not $maps.KindAliasMap.ContainsKey($rawKind)) {
		throw "Unknown metadata type '$rawKind'."
	}
	$objType = $maps.KindAliasMap[$rawKind]
	$typePlural = $maps.TypePluralMap[$objType]
	$typeDir = Join-Path $cfgRoot $typePlural

	return [pscustomobject]@{
		ConfigDir  = $cfgRoot
		ConfigXml  = $cfgXml
		ObjType    = $objType
		ObjName    = $objName
		TypePlural = $typePlural
		ObjXml     = Join-Path $typeDir "$objName.xml"
		ObjDir     = Join-Path $typeDir $objName
		TargetRef  = "${objType}.${objName}"
	}
}

function New-1CRefPatternRegex {
	param(
		[string]$Pattern,
		[switch]$DisallowLeadingDot,
		[switch]$RequireIdentAfterDot
	)
	$escaped = [regex]::Escape($Pattern)
	$prefix = if ($DisallowLeadingDot) {
		'(?<![\p{L}\p{Nd}_.])'
	} elseif ($Pattern.Length -gt 0 -and $Pattern[0] -match '[\p{L}\p{Nd}_]') {
		'(?<![\p{L}\p{Nd}_])'
	} else {
		''
	}
	$suffix = if ($RequireIdentAfterDot) {
		'(?=[\p{L}_])'
	} elseif ($Pattern.Length -gt 0 -and $Pattern[$Pattern.Length - 1] -match '[\p{L}\p{Nd}_]') {
		'(?![\p{L}\p{Nd}_])'
	} else {
		''
	}
	return New-Object System.Text.RegularExpressions.Regex(
		"$prefix$escaped$suffix",
		[System.Text.RegularExpressions.RegexOptions]::IgnoreCase
	)
}

function New-1CRefReplaceRegex {
	param(
		[string]$PrefixText,
		[string]$ObjName,
		[string]$SuffixText = '',
		[switch]$DisallowLeadingDot,
		[switch]$RequireIdentAfterDot
	)
	$lead = if ($DisallowLeadingDot) {
		'(?<![\p{L}\p{Nd}_.])'
	} elseif ($PrefixText.Length -gt 0 -and $PrefixText[0] -match '[\p{L}\p{Nd}_]') {
		'(?<![\p{L}\p{Nd}_])'
	} elseif ($PrefixText.Length -eq 0 -and $ObjName.Length -gt 0 -and $ObjName[0] -match '[\p{L}\p{Nd}_]') {
		'(?<![\p{L}\p{Nd}_])'
	} else {
		''
	}
	$trail = if ($RequireIdentAfterDot) {
		'(?=[\p{L}_])'
	} elseif ($SuffixText.Length -gt 0 -and $SuffixText[$SuffixText.Length - 1] -match '[\p{L}\p{Nd}_]') {
		'(?![\p{L}\p{Nd}_])'
	} elseif ($SuffixText.Length -eq 0 -and $ObjName.Length -gt 0 -and $ObjName[$ObjName.Length - 1] -match '[\p{L}\p{Nd}_]') {
		'(?![\p{L}\p{Nd}_])'
	} else {
		''
	}
	$preEsc = [regex]::Escape($PrefixText)
	$nameEsc = [regex]::Escape($ObjName)
	$sufEsc = [regex]::Escape($SuffixText)
	return New-Object System.Text.RegularExpressions.Regex(
		"${lead}(?<pre>${preEsc})(?<name>${nameEsc})(?<post>${sufEsc})${trail}",
		[System.Text.RegularExpressions.RegexOptions]::IgnoreCase
	)
}

function Get-1CReferencePatternSpecs {
	param(
		[Parameter(Mandatory)][string]$ObjType,
		[Parameter(Mandatory)][string]$ObjName,
		[string]$EdsSource = ""
	)

	$maps = Get-1CMetaTypeMaps
	$targetRef = if ($EdsSource) { "ExternalDataSource.$EdsSource.Table.$ObjName" } else { "${ObjType}.${ObjName}" }
	$typePlural = if ($EdsSource) { "" } else { $maps.TypePluralMap[$ObjType] }

	$xmlPatternSpecs = New-Object System.Collections.Generic.List[object]
	$bslPatternSpecs = New-Object System.Collections.Generic.List[object]
	$xmlSeen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
	$bslSeen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

	$addSpec = {
		param(
			[string]$Label,
			[System.Text.RegularExpressions.Regex]$Regex,
			[System.Text.RegularExpressions.Regex]$ReplaceRegex,
			[bool]$InXml,
			[bool]$InBsl,
			[bool]$IsCommonModuleCall = $false
		)
		$spec = [pscustomobject]@{
			Label              = $Label
			Regex              = $Regex
			ReplaceRegex       = $ReplaceRegex
			IsCommonModuleCall = $IsCommonModuleCall
		}
		if ($InXml -and $xmlSeen.Add($Label)) { [void]$xmlPatternSpecs.Add($spec) }
		if ($InBsl -and $bslSeen.Add($Label)) { [void]$bslPatternSpecs.Add($spec) }
	}

	# 1) Derived XML/BSL type references: CatalogRef.Name, CatalogManager.Name, InformationRegisterRecordSet.Name, ...
	if ($EdsSource) {
		foreach ($prefix in @(
			"ExternalDataSourceTableManager","ExternalDataSourceTableObject","ExternalDataSourceTableRef",
			"ExternalDataSourceTableList","ExternalDataSourceTableRecord","ExternalDataSourceTableRecordSet",
			"ExternalDataSourceTableRecordKey","ExternalDataSourceTableRecordManager"
		)) {
			$pat = "$prefix.$EdsSource.$ObjName"
			& $addSpec $pat (New-1CRefPatternRegex $pat) (New-1CRefReplaceRegex "$prefix.$EdsSource." $ObjName) $true $true $false
		}
		foreach ($prefix in @(
			"ВнешнийИсточникДанныхТаблицаМенеджер","ВнешнийИсточникДанныхТаблицаОбъект","ВнешнийИсточникДанныхТаблицаСсылка",
			"ВнешнийИсточникДанныхТаблицаСписок","ВнешнийИсточникДанныхТаблицаЗапись","ВнешнийИсточникДанныхТаблицаНаборЗаписей",
			"ВнешнийИсточникДанныхТаблицаКлючЗаписи","ВнешнийИсточникДанныхТаблицаМенеджерЗаписи"
		)) {
			$pat = "$prefix.$EdsSource.$ObjName"
			& $addSpec $pat (New-1CRefPatternRegex $pat) (New-1CRefReplaceRegex "$prefix.$EdsSource." $ObjName) $false $true $false
		}
	} elseif ($maps.TypeDerivedPrefixes.ContainsKey($ObjType)) {
		foreach ($prefix in $maps.TypeDerivedPrefixes[$ObjType]) {
			$pat = "$prefix.$ObjName"
			& $addSpec $pat (New-1CRefPatternRegex $pat) (New-1CRefReplaceRegex "$prefix." $ObjName) $true $true $false
		}
	}

	if (-not $EdsSource -and $maps.TypeRuDerivedPrefixes.ContainsKey($ObjType)) {
		foreach ($prefix in $maps.TypeRuDerivedPrefixes[$ObjType]) {
			$pat = "$prefix.$ObjName"
			& $addSpec $pat (New-1CRefPatternRegex $pat) (New-1CRefReplaceRegex "$prefix." $ObjName) $false $true $false
		}
	}

	# 2) BSL & query & metadata references: Справочники.Name, Catalogs.Name, Справочник.Name, Catalog.Name
	if ($EdsSource) {
		foreach ($pair in @(
			@("ExternalDataSource.$EdsSource.Table.", $ObjName),
			@("ExternalDataSources.$EdsSource.Tables.", $ObjName),
			@("ВнешнийИсточникДанных.$EdsSource.Таблица.", $ObjName),
			@("ВнешниеИсточникиДанных.$EdsSource.Таблицы.", $ObjName)
		)) {
			$pat = "$($pair[0])$($pair[1])"
			& $addSpec $pat (New-1CRefPatternRegex $pat) (New-1CRefReplaceRegex $pair[0] $pair[1]) $true $true $false
		}
	} else {
		$ruMgr = $maps.TypeRuManager[$ObjType]
		if ($ruMgr) {
			$pat = "$ruMgr.$ObjName"
			& $addSpec $pat (New-1CRefPatternRegex $pat) (New-1CRefReplaceRegex "$ruMgr." $ObjName) $true $true $false
		}
		if ($typePlural) {
			$enMgrPat = "$typePlural.$ObjName"
			& $addSpec $enMgrPat (New-1CRefPatternRegex $enMgrPat) (New-1CRefReplaceRegex "$typePlural." $ObjName) $true $true $false
		}
		$ruSing = $maps.TypeRuSingular[$ObjType]
		if ($ruSing) {
			$pat = "$ruSing.$ObjName"
			& $addSpec $pat (New-1CRefPatternRegex $pat) (New-1CRefReplaceRegex "$ruSing." $ObjName) $true $true $false
		}
		& $addSpec $targetRef (New-1CRefPatternRegex $targetRef) (New-1CRefReplaceRegex "${ObjType}." $ObjName) $true $true $false
	}

	if ($ObjType -eq "CommonPicture") {
		foreach ($prefix in @("БиблиотекаКартинок", "PictureLib")) {
			$pat = "$prefix.$ObjName"
			& $addSpec $pat (New-1CRefPatternRegex $pat) (New-1CRefReplaceRegex "$prefix." $ObjName) $true $true $false
		}
	}

	if ($ObjType -in @("StyleItem", "PaletteColor")) {
		$prefix = if ($ObjType -eq "StyleItem") { "style:" } else { "pal:" }
		$pat = "$prefix$ObjName"
		& $addSpec $pat (New-1CRefPatternRegex $pat) (New-1CRefReplaceRegex $prefix $ObjName) $true $false $false
	}

	# 3) CommonModule: handler tags in XML + method calls in BSL and SKD expressions (ModuleName.Method)
	if ($ObjType -eq "CommonModule") {
		foreach ($tagName in @("Handler", "MethodName")) {
			$tagPat = "<$tagName>$ObjName."
			& $addSpec $tagPat (New-1CRefPatternRegex $tagPat -RequireIdentAfterDot) (New-1CRefReplaceRegex "<$tagName>" $ObjName "." -RequireIdentAfterDot) $true $false $false
		}
		$modCallPat = "$ObjName."
		& $addSpec $modCallPat (New-1CRefPatternRegex $modCallPat -DisallowLeadingDot -RequireIdentAfterDot) (New-1CRefReplaceRegex "" $ObjName "." -DisallowLeadingDot -RequireIdentAfterDot) $true $true $true
	}

	# 4) Global BSL functions taking metadata object name as string literal
	$escapedObjName = [regex]::Escape($ObjName)
	if ($ObjType -eq "CommonTemplate") {
		$re = New-Object System.Text.RegularExpressions.Regex(
			"(?<![\p{L}\p{Nd}_])(?<pre>(?:ПолучитьОбщийМакет|GetCommonTemplate)\s*\(\s*`")(?<name>$escapedObjName)(?<post>`"\s*\))",
			[System.Text.RegularExpressions.RegexOptions]::IgnoreCase
		)
		& $addSpec "ПолучитьОбщийМакет(`"$ObjName`")" $re $re $false $true $false
	} elseif ($ObjType -eq "Role") {
		$re = New-Object System.Text.RegularExpressions.Regex(
			"(?<![\p{L}\p{Nd}_])(?<pre>(?:РольДоступна|IsInRole)\s*\(\s*`")(?<name>$escapedObjName)(?<post>`"\s*\))",
			[System.Text.RegularExpressions.RegexOptions]::IgnoreCase
		)
		& $addSpec "РольДоступна(`"$ObjName`")" $re $re $false $true $false
	} elseif ($ObjType -eq "FunctionalOption") {
		$re = New-Object System.Text.RegularExpressions.Regex(
			"(?<![\p{L}\p{Nd}_])(?<pre>(?:ПолучитьФункциональнуюОпцию|GetFunctionalOption)\s*\(\s*`")(?<name>$escapedObjName)(?<post>`"\s*\))",
			[System.Text.RegularExpressions.RegexOptions]::IgnoreCase
		)
		& $addSpec "ПолучитьФункциональнуюОпцию(`"$ObjName`")" $re $re $false $true $false
	}

	return [pscustomobject]@{
		TargetRef = $targetRef
		XmlSpecs  = $xmlPatternSpecs.ToArray()
		BslSpecs  = $bslPatternSpecs.ToArray()
	}
}

function Test-1CFormSlotValue {
	param(
		[string]$Val,
		[string]$ObjType,
		[string]$ObjName,
		[string]$TargetRef
	)
	if (-not $Val) { return $false }
	if ($ObjType -eq "CommonForm") {
		return $Val.Equals("CommonForm.$ObjName", [System.StringComparison]::OrdinalIgnoreCase)
	}
	if ($Val.StartsWith("${TargetRef}.Form.", [System.StringComparison]::OrdinalIgnoreCase)) {
		return $true
	}
	if ($ObjType -eq "ExternalDataSource" -and $Val -imatch ("^" + [regex]::Escape("ExternalDataSource.${ObjName}") + "\.Table\.[^.]+\.Form\.")) {
		return $true
	}
	return $false
}

function Get-1CFormSlotRegex {
	param(
		[string]$ObjType,
		[string]$ObjName,
		[string]$TargetRef
	)
	$formSlotInner = if ($ObjType -eq "CommonForm") {
		[regex]::Escape("CommonForm.${ObjName}")
	} elseif ($ObjType -eq "ExternalDataSource") {
		[regex]::Escape("ExternalDataSource.${ObjName}") + "(?:\.Table\.[^<]+)?\.Form\.[^<]+"
	} else {
		[regex]::Escape($TargetRef) + "\.Form\.[^<]+"
	}
	return New-Object System.Text.RegularExpressions.Regex(
		"<([A-Za-z0-9_.]+)>($formSlotInner)</\1>",
		[System.Text.RegularExpressions.RegexOptions]::IgnoreCase
	)
}

function Get-1CConfigurationPropertyReferences {
	param(
		[string]$XmlPath,
		[string]$RefTarget,
		[object[]]$XmlPatterns,
		$SkipSlotPatterns
	)
	$maps = Get-1CMetaTypeMaps
	$found = New-Object System.Collections.Generic.List[string]
	$doc = New-Object System.Xml.XmlDocument
	$doc.XmlResolver = $null
	$settings = New-Object System.Xml.XmlReaderSettings
	$settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
	$settings.XmlResolver = $null
	$reader = [System.Xml.XmlReader]::Create($XmlPath, $settings)
	try { $doc.Load($reader) } finally { $reader.Dispose() }

	$nsMgr = New-Object System.Xml.XmlNamespaceManager($doc.NameTable)
	$nsMgr.AddNamespace("md", "http://v8.1c.ru/8.3/MDClasses")
	$propsNode = $doc.DocumentElement.SelectSingleNode("md:Configuration/md:Properties", $nsMgr)
	if (-not $propsNode) { return ,$found.ToArray() }

	$nonRefProps = $maps.NonRefConfigProps
	$skipAttrNames = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
	foreach ($an in @('uuid', 'id', 'version', 'category', 'formatted', 'format')) { [void]$skipAttrNames.Add($an) }
	$seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
	foreach ($prop in $propsNode.ChildNodes) {
		if ($prop.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
		if ($nonRefProps.Contains($prop.LocalName)) { continue }

		$leaves = @($prop.SelectNodes(".//*[not(*)]"))
		if ($leaves.Count -eq 0) { $leaves = @($prop) }

		foreach ($leaf in $leaves) {
			$val = $leaf.InnerText.Trim()
			if ($val) {
				$matchedVal = $false
				if ($val.Equals($RefTarget, [System.StringComparison]::OrdinalIgnoreCase) -or
					$val.StartsWith("$RefTarget.", [System.StringComparison]::OrdinalIgnoreCase)) {
					$matchedVal = $true
				} else {
					foreach ($spec in $XmlPatterns) {
						if ($spec.Regex.IsMatch($val)) { $matchedVal = $true; break }
					}
				}
				if ($matchedVal) {
					$patLabel = "<$($prop.LocalName)>$val"
					if (($null -eq $SkipSlotPatterns -or -not $SkipSlotPatterns.Contains($patLabel)) -and $seen.Add($patLabel)) {
						$found.Add($patLabel)
					}
				}
			}
		}

		foreach ($attr in @($prop.SelectNodes("descendant-or-self::*/@*"))) {
			if (-not $attr) { continue }
			if ($attr.Prefix -eq 'xmlns' -or $attr.Name -eq 'xmlns' -or $attr.NamespaceURI -eq 'http://www.w3.org/2001/XMLSchema-instance') { continue }
			if ($skipAttrNames.Contains($attr.LocalName)) { continue }
			$aval = $attr.Value.Trim()
			if (-not $aval) { continue }
			$matchedAttr = $false
			if ($aval.Equals($RefTarget, [System.StringComparison]::OrdinalIgnoreCase) -or
				$aval.StartsWith("$RefTarget.", [System.StringComparison]::OrdinalIgnoreCase)) {
				$matchedAttr = $true
			} else {
				foreach ($spec in $XmlPatterns) {
					if ($spec.IsCommonModuleCall) { continue }
					if ($spec.Regex.IsMatch($aval)) { $matchedAttr = $true; break }
				}
			}
			if ($matchedAttr) {
				$patLabel = "<$($prop.LocalName) @$($attr.Name)>$aval"
				if (($null -eq $SkipSlotPatterns -or -not $SkipSlotPatterns.Contains($patLabel)) -and $seen.Add($patLabel)) {
					$found.Add($patLabel)
				}
			}
		}
	}
	return ,$found.ToArray()
}

function Find-1CMetadataReferences {
	param(
		[Parameter(Mandatory)][string]$ConfigDir,
		[Parameter(Mandatory)][string]$ObjType,
		[Parameter(Mandatory)][string]$ObjName,
		[string]$EdsSource = "",
		[string]$ExcludeFile = "",
		[string[]]$ExcludeDirPrefixes = @(),
		[switch]$IncludeSubsystems,
		[string]$ObjectUuid = ""
	)

	$specBundle = Get-1CReferencePatternSpecs -ObjType $ObjType -ObjName $ObjName -EdsSource $EdsSource
	$targetRef = $specBundle.TargetRef
	$xmlSpecs = $specBundle.XmlSpecs
	# UUIDs survive a rename. Use this extra pattern only for the reference scan.
	$scanXmlSpecs = $xmlSpecs
	$uuidRef = ""
	if ($ObjectUuid) {
		$uuidRef = "0:$ObjectUuid"
		$scanXmlSpecs = @($xmlSpecs) + [pscustomobject]@{
			Label = $uuidRef; Regex = New-1CRefPatternRegex $uuidRef; IsCommonModuleCall = $false
		}
	}
	$bslSpecs = $specBundle.BslSpecs
	$formSlotRe = Get-1CFormSlotRegex -ObjType $ObjType -ObjName $ObjName -TargetRef $targetRef

	$references = New-Object System.Collections.Generic.List[object]
	$formSlotFiles = @{}
	$matchedXmlFiles = New-Object System.Collections.Generic.List[string]
	$matchedBslFiles = New-Object System.Collections.Generic.List[string]
	$matchedXmlSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
	$matchedBslSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
	$configXmlHasPropRefs = $false

	$searchExtensions = @(".xml", ".bsl")

	foreach ($filePath in [System.IO.Directory]::EnumerateFiles($ConfigDir, "*.*", [System.IO.SearchOption]::AllDirectories)) {
		$ext = [System.IO.Path]::GetExtension($filePath).ToLowerInvariant()
		if ($searchExtensions -notcontains $ext) { continue }

		# Skip own files (trailing separator prevents Catalogs\Foo from skipping Catalogs\FooBar)
		if ($ExcludeFile -and $filePath.Equals($ExcludeFile, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
		if ($ExcludeDirPrefixes -and $ExcludeDirPrefixes.Count -gt 0) {
			$skip = $false
			foreach ($edPrefix in $ExcludeDirPrefixes) {
				if ($edPrefix -and $filePath.StartsWith($edPrefix, [System.StringComparison]::OrdinalIgnoreCase)) { $skip = $true; break }
			}
			if ($skip) { continue }
		}

		$relPath = $filePath.Substring($ConfigDir.Length + 1)
		$isConfigXml = ($relPath -eq "Configuration.xml")
		$isSubsystemFile = $relPath.StartsWith("Subsystems\", [System.StringComparison]::OrdinalIgnoreCase) -or $relPath.StartsWith("Subsystems/", [System.StringComparison]::OrdinalIgnoreCase)
		if ($relPath -eq "ConfigDumpInfo.xml") { continue }

		$content = [System.IO.File]::ReadAllText($filePath, [System.Text.Encoding]::UTF8)

		# A form may store only 0:<uuid>, without the object's name.
		if ($content.IndexOf($ObjName, [System.StringComparison]::OrdinalIgnoreCase) -lt 0 -and
			($ext -ne ".xml" -or -not $uuidRef -or $content.IndexOf($uuidRef, [System.StringComparison]::OrdinalIgnoreCase) -lt 0)) { continue }

		$configSlotPatterns = $null
		$hadFormSlot = $false
		if ($ext -eq ".xml") {
			$slotMatches = $formSlotRe.Matches($content)
			if ($slotMatches.Count -gt 0) {
				$hadFormSlot = $true
				$formSlotFiles[$filePath] = $relPath
				if ($isConfigXml) {
					$configSlotPatterns = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
					$configXmlHasPropRefs = $true
				} elseif (-not $isSubsystemFile -or $IncludeSubsystems) {
					if ($matchedXmlSet.Add($filePath)) { [void]$matchedXmlFiles.Add($filePath) }
				}
				foreach ($m in $slotMatches) {
					$slotPat = "<$($m.Groups[1].Value)>$($m.Groups[2].Value)"
					[void]$references.Add(@{ File = $relPath; FullPath = $filePath; Pattern = $slotPat; FormSlot = $true })
					if ($null -ne $configSlotPatterns) { [void]$configSlotPatterns.Add($slotPat) }
				}
			}
		}

		if ($isConfigXml) {
			$cfgPropsRefs = Get-1CConfigurationPropertyReferences -XmlPath $filePath -RefTarget $targetRef -XmlPatterns $scanXmlSpecs -SkipSlotPatterns $configSlotPatterns
			foreach ($cRef in @($cfgPropsRefs)) {
				if ($cRef) {
					$configXmlHasPropRefs = $true
					[void]$references.Add(@{ File = $relPath; FullPath = $filePath; Pattern = $cRef; FormSlot = $false })
				}
			}
			continue
		}

		if ($isSubsystemFile -and -not $IncludeSubsystems) { continue }

		$contentNoSlots = if ($hadFormSlot) { $formSlotRe.Replace($content, "") } else { $content }

		$activeSpecs = if ($ext -eq ".bsl") { $bslSpecs } else { $scanXmlSpecs }
		foreach ($spec in $activeSpecs) {
			if ($spec.Regex.IsMatch($contentNoSlots)) {
				[void]$references.Add(@{ File = $relPath; FullPath = $filePath; Pattern = $spec.Label; FormSlot = $false })
				if ($ext -eq ".bsl") {
					if ($matchedBslSet.Add($filePath)) { [void]$matchedBslFiles.Add($filePath) }
				} else {
					if ($matchedXmlSet.Add($filePath)) { [void]$matchedXmlFiles.Add($filePath) }
				}
				break
			}
		}
	}

	return [pscustomobject]@{
		TargetRef            = $targetRef
		XmlSpecs             = $xmlSpecs
		BslSpecs             = $bslSpecs
		FormSlotRegex        = $formSlotRe
		References           = $references.ToArray()
		FormSlotFiles        = $formSlotFiles
		MatchedXmlFiles      = $matchedXmlFiles.ToArray()
		MatchedBslFiles      = $matchedBslFiles.ToArray()
		ConfigXmlHasPropRefs = $configXmlHasPropRefs
	}
}

function Save-1CXmlPreservingStyle {
	param(
		[Parameter(Mandatory)][System.Xml.XmlDocument]$Doc,
		[Parameter(Mandatory)][string]$Path,
		[string]$DefaultEol = "`r`n"
	)

	$encBom = New-Object System.Text.UTF8Encoding($true)
	$settings = New-Object System.Xml.XmlWriterSettings
	$settings.Encoding = $encBom
	$settings.Indent = $false
	$settings.NewLineHandling = [System.Xml.NewLineHandling]::None

	$memStream = New-Object System.IO.MemoryStream
	$writer = [System.Xml.XmlWriter]::Create($memStream, $settings)
	$Doc.Save($writer)
	$writer.Flush(); $writer.Close()

	$xmlText = [System.Text.Encoding]::UTF8.GetString($memStream.ToArray())
	$memStream.Close()
	if ($xmlText.Length -gt 0 -and $xmlText[0] -eq [char]0xFEFF) { $xmlText = $xmlText.Substring(1) }
	$xmlText = $xmlText.Replace('encoding="utf-8"', 'encoding="UTF-8"')
	$xmlText = [regex]::Replace($xmlText, '(?s)<!\[CDATA\[.*?\]\]>|<!--.*?-->|<\?.*?\?>|(?<=\S) />', { param($m) if ($m.Value -eq ' />') { '/>' } else { $m.Value } })
	$targetEol = if ((Test-Path -LiteralPath $Path) -and ([System.IO.File]::ReadAllText($Path) -notmatch "`r`n")) { "`n" } else { $DefaultEol }
	$xmlText = ($xmlText -replace "`r`n", "`n") -replace "`n", $targetEol
	[System.IO.File]::WriteAllText($Path, $xmlText, $encBom)
}

function Read-1CTextPreservingMeta {
	param([Parameter(Mandatory)][string]$Path)
	$bytes = [System.IO.File]::ReadAllBytes($Path)
	$hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
	$start = if ($hasBom) { 3 } else { 0 }
	$text = [System.Text.Encoding]::UTF8.GetString($bytes, $start, $bytes.Length - $start)
	$eol = if ($text.Contains("`r`n")) { "`r`n" } elseif ($text.Contains("`n")) { "`n" } else { "`r`n" }
	return [pscustomobject]@{
		Text   = $text
		HasBom = $hasBom
		Eol    = $eol
	}
}

function Write-1CTextPreservingMeta {
	param(
		[Parameter(Mandatory)][string]$Path,
		[Parameter(Mandatory)][string]$Text,
		[bool]$HasBom = $true
	)
	$enc = New-Object System.Text.UTF8Encoding($HasBom)
	[System.IO.File]::WriteAllText($Path, $Text, $enc)
}

function Invoke-1CSpecReplaceOnString {
	param(
		[string]$Text,
		[object[]]$Specs,
		[string]$NewName
	)
	$result = $Text
	$total = 0
	foreach ($spec in $Specs) {
		if (-not $spec.ReplaceRegex) { continue }
		$script:__repCount = 0
		$result = $spec.ReplaceRegex.Replace($result, {
			param($m)
			$script:__repCount++
			return ($m.Groups['pre'].Value + $NewName + $m.Groups['post'].Value)
		})
		$total += $script:__repCount
	}
	return [pscustomobject]@{
		Text             = $result
		ReplacementCount = $total
	}
}

function Update-1CBslReferences {
	param(
		[Parameter(Mandatory)][string]$Text,
		[Parameter(Mandatory)][object[]]$BslSpecs,
		[Parameter(Mandatory)][string]$NewName
	)

	# Walk line by line respecting BSL string literals (including multiline '|' query strings)
	# and skipping trailing '//' comments outside string literals.
	$sb = New-Object System.Text.StringBuilder ($Text.Length + 64)
	$len = $Text.Length
	$pos = 0
	$inString = $false
	$totalReplaced = 0

	while ($pos -lt $len) {
		$nlIdx = $Text.IndexOf("`n", $pos)
		$lineEnd = if ($nlIdx -ge 0) { $nlIdx + 1 } else { $len }
		$line = $Text.Substring($pos, $lineEnd - $pos)
		$pos = $lineEnd

		$eolPart = ''
		if ($line.EndsWith("`r`n")) {
			$body = $line.Substring(0, $line.Length - 2)
			$eolPart = "`r`n"
		} elseif ($line.EndsWith("`n")) {
			$body = $line.Substring(0, $line.Length - 1)
			$eolPart = "`n"
		} else {
			$body = $line
		}

		$scanStart = 0
		if ($inString) {
			# Inside a multiline string: lines starting with optional whitespace + '//' are comments;
			# lines starting with optional whitespace + '|' continue the string literal.
			$trimmed = $body.TrimStart(" ", "`t")
			if ($trimmed.StartsWith("//")) {
				[void]$sb.Append($line)
				continue
			} elseif ($trimmed.StartsWith("|")) {
				$scanStart = $body.IndexOf('|') + 1
			} else {
				# Malformed / closed string recovery
				$inString = $false
			}
		}

		$commentIdx = -1
		for ($i = $scanStart; $i -lt $body.Length; $i++) {
			$ch = $body[$i]
			if ($inString) {
				if ($ch -eq '"') {
					if ($i + 1 -lt $body.Length -and $body[$i + 1] -eq '"') {
						$i++ # escaped quote ""
					} else {
						$inString = $false
					}
				}
			} else {
				if ($ch -eq '"') {
					$inString = $true
				} elseif ($ch -eq '/' -and $i + 1 -lt $body.Length -and $body[$i + 1] -eq '/') {
					$commentIdx = $i
					break
				}
			}
		}

		if ($commentIdx -ge 0) {
			$codePart = $body.Substring(0, $commentIdx)
			$commentPart = $body.Substring($commentIdx)
			$rep = Invoke-1CSpecReplaceOnString -Text $codePart -Specs $BslSpecs -NewName $NewName
			$totalReplaced += $rep.ReplacementCount
			[void]$sb.Append($rep.Text)
			[void]$sb.Append($commentPart)
			[void]$sb.Append($eolPart)
		} else {
			$rep = Invoke-1CSpecReplaceOnString -Text $body -Specs $BslSpecs -NewName $NewName
			$totalReplaced += $rep.ReplacementCount
			[void]$sb.Append($rep.Text)
			[void]$sb.Append($eolPart)
		}
	}

	return [pscustomobject]@{
		Text             = $sb.ToString()
		ReplacementCount = $totalReplaced
	}
}

function Test-1CNodeInsideDescriptiveTag {
	param(
		[System.Xml.XmlNode]$Node,
		[System.Collections.Generic.HashSet[string]]$DescriptiveTags
	)
	$cur = $Node.ParentNode
	while ($cur -and $cur.NodeType -eq [System.Xml.XmlNodeType]::Element) {
		if ($DescriptiveTags.Contains($cur.LocalName)) { return $true }
		$cur = $cur.ParentNode
	}
	return $false
}

function Update-1CXmlTextReferences {
	param(
		[Parameter(Mandatory)][System.Xml.XmlDocument]$Doc,
		[Parameter(Mandatory)][object[]]$XmlSpecs,
		[Parameter(Mandatory)][string]$OldName,
		[Parameter(Mandatory)][string]$NewName,
		[string]$ObjType = "",
		[bool]$SkipDescriptive = $true,
		[bool]$UpdateGeneratedTypes = $false
	)

	$maps = Get-1CMetaTypeMaps
	$descriptiveTags = $maps.DescriptiveXmlTags
	$total = 0

	# Split specs: bare CommonModule calls vs tag-prefixed Handler/MethodName vs standard metadata refs
	$standardSpecs = @()
	$commonModCallSpecs = @()
	foreach ($s in $XmlSpecs) {
		if ($s.IsCommonModuleCall) {
			$commonModCallSpecs += $s
		} elseif (-not $s.Label.StartsWith('<')) {
			$standardSpecs += $s
		}
	}

	# 1) Optional: <xr:GeneratedType name="Prefix.OldName[.Sub]"> attributes (used on the object's own XML)
	if ($UpdateGeneratedTypes) {
		$gtRe = New-Object System.Text.RegularExpressions.Regex(
			"^(?<pre>[^.]+\.)(?<name>$([regex]::Escape($OldName)))(?<post>(?:\..+)?)$",
			[System.Text.RegularExpressions.RegexOptions]::IgnoreCase
		)
		foreach ($gt in $Doc.SelectNodes("//*[local-name()='GeneratedType']")) {
			$attrVal = $gt.GetAttribute("name")
			if (-not $attrVal) { continue }
			$m = $gtRe.Match($attrVal)
			if ($m.Success) {
				$newAttr = $m.Groups['pre'].Value + $NewName + $m.Groups['post'].Value
				if ($newAttr -cne $attrVal) {
					$gt.SetAttribute("name", $newAttr)
					$total++
				}
			}
		}
	}

	# 2) Walk all Text and CDATA nodes (never XML comments or element/attribute names)
	$cmTagRe = if ($ObjType -eq "CommonModule") {
		New-Object System.Text.RegularExpressions.Regex(
			"^(?<pre>)(?<name>$([regex]::Escape($OldName)))(?<post>\.(?=[\p{L}_]))",
			[System.Text.RegularExpressions.RegexOptions]::IgnoreCase
		)
	} else { $null }

	foreach ($textNode in @($Doc.SelectNodes("//text()"))) {
		if ($textNode.NodeType -ne [System.Xml.XmlNodeType]::Text -and $textNode.NodeType -ne [System.Xml.XmlNodeType]::CDATA) { continue }
		$val = $textNode.Value
		if (-not $val -or $val.IndexOf($OldName, [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
		if ($SkipDescriptive -and (Test-1CNodeInsideDescriptiveTag -Node $textNode -DescriptiveTags $descriptiveTags)) { continue }

		$parentLocal = if ($textNode.ParentNode) { $textNode.ParentNode.LocalName } else { "" }
		# Never rewrite metadata <Name> via generic reference patterns (handled explicitly);
		# keep case-sensitive -ceq so Roles/*/Ext/Rights.xml <name>Catalog.OldName</name> IS updated.
		if ($parentLocal -ceq "Name") { continue }

		$updated = $val
		$nodeCount = 0

		# CommonModule <Handler>OldName.Proc</Handler> and <MethodName>OldName.Proc</MethodName>
		if ($null -ne $cmTagRe -and ($parentLocal -eq "Handler" -or $parentLocal -eq "MethodName")) {
			$trimmed = $updated.Trim()
			$m = $cmTagRe.Match($trimmed)
			if ($m.Success) {
				$leadWs = $updated.Substring(0, $updated.IndexOf($trimmed))
				$tailWs = $updated.Substring($leadWs.Length + $trimmed.Length)
				$newTrimmed = $NewName + $trimmed.Substring($m.Groups['name'].Length)
				if ($newTrimmed -cne $trimmed) {
					$updated = $leadWs + $newTrimmed + $tailWs
					$nodeCount++
				}
			}
		}

		# Standard metadata references (CatalogRef.X, Document.X, Справочник.X, etc.)
		if ($standardSpecs.Count -gt 0) {
			$rep = Invoke-1CSpecReplaceOnString -Text $updated -Specs $standardSpecs -NewName $NewName
			if ($rep.ReplacementCount -gt 0) {
				$updated = $rep.Text
				$nodeCount += $rep.ReplacementCount
			}
		}

		# CommonModule bare calls inside SKD/Form expressions and query/expression elements
		if ($commonModCallSpecs.Count -gt 0 -and $parentLocal -ne "Handler" -and $parentLocal -ne "MethodName") {
			$repCm = Invoke-1CSpecReplaceOnString -Text $updated -Specs $commonModCallSpecs -NewName $NewName
			if ($repCm.ReplacementCount -gt 0) {
				$updated = $repCm.Text
				$nodeCount += $repCm.ReplacementCount
			}
		}

		if ($nodeCount -gt 0 -and $updated -cne $val) {
			$textNode.Value = $updated
			$total += $nodeCount
		}
	}

	# 3) Walk XML attribute values for qualified metadata references:
	#    - Ext/CommandInterface.xml: <Command name="Catalog.OldName.StandardCommand.OpenList">
	#    - Ext/CommandInterface.xml, Ext/HomePageWorkArea.xml, Form.xml, object XML: <xr:Value name="Role.OldRole">
	#    - Form.xml DynamicList / AdditionalColumns: table="Catalog.OldName..."
	#    Uses $standardSpecs only (strict prefixed refs; never bare CommonModule calls and never xmlns/xsi/uuid/id/version/GeneratedType).
	if ($standardSpecs.Count -gt 0) {
		$skipAttrNames = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
		foreach ($an in @('uuid', 'id', 'version', 'category', 'formatted', 'format')) { [void]$skipAttrNames.Add($an) }

		foreach ($attr in @($Doc.SelectNodes("//@*"))) {
			if ($attr.Prefix -eq 'xmlns' -or $attr.Name -eq 'xmlns') { continue }
			if ($attr.NamespaceURI -eq 'http://www.w3.org/2001/XMLSchema-instance') { continue }
			if ($skipAttrNames.Contains($attr.LocalName)) { continue }

			$val = $attr.Value
			if (-not $val -or $val.IndexOf($OldName, [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }

			$ownerEl = $attr.OwnerElement
			if ($ownerEl) {
				# GeneratedType/@name is handled explicitly in step (1) when -UpdateGeneratedTypes is true
				if ($ownerEl.LocalName -eq 'GeneratedType' -and $attr.LocalName -eq 'name') { continue }
				if ($SkipDescriptive -and ($descriptiveTags.Contains($ownerEl.LocalName) -or (Test-1CNodeInsideDescriptiveTag -Node $ownerEl -DescriptiveTags $descriptiveTags))) { continue }
			}

			$repAttr = Invoke-1CSpecReplaceOnString -Text $val -Specs $standardSpecs -NewName $NewName
			if ($repAttr.ReplacementCount -gt 0 -and $repAttr.Text -cne $val) {
				$attr.Value = $repAttr.Text
				$total += $repAttr.ReplacementCount
			}
		}
	}

	return $total
}

function Update-1CConfigurationPropertiesReferences {
	param(
		[Parameter(Mandatory)][System.Xml.XmlDocument]$Doc,
		[Parameter(Mandatory)][object[]]$XmlSpecs,
		[Parameter(Mandatory)][string]$OldRef,
		[Parameter(Mandatory)][string]$NewRef,
		[Parameter(Mandatory)][string]$OldName,
		[Parameter(Mandatory)][string]$NewName
	)

	$maps = Get-1CMetaTypeMaps
	$nsMgr = New-Object System.Xml.XmlNamespaceManager($Doc.NameTable)
	$nsMgr.AddNamespace("md", "http://v8.1c.ru/8.3/MDClasses")
	$propsNode = $Doc.DocumentElement.SelectSingleNode("md:Configuration/md:Properties", $nsMgr)
	if (-not $propsNode) { return 0 }

	$nonRefProps = $maps.NonRefConfigProps
	$standardSpecs = @($XmlSpecs | Where-Object { -not $_.IsCommonModuleCall -and -not $_.Label.StartsWith('<') })
	$skipAttrNames = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
	foreach ($an in @('uuid', 'id', 'version', 'category', 'formatted', 'format')) { [void]$skipAttrNames.Add($an) }
	$total = 0

	foreach ($prop in $propsNode.ChildNodes) {
		if ($prop.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
		if ($nonRefProps.Contains($prop.LocalName)) { continue }

		$leaves = @($prop.SelectNodes(".//*[not(*)]"))
		if ($leaves.Count -eq 0) { $leaves = @($prop) }

		foreach ($leaf in $leaves) {
			$raw = $leaf.InnerText
			$val = $raw.Trim()
			if ($val -and $val.IndexOf($OldName, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
				$newVal = $val
				if ($val.Equals($OldRef, [System.StringComparison]::OrdinalIgnoreCase)) {
					$newVal = $NewRef
				} elseif ($val.StartsWith("$OldRef.", [System.StringComparison]::OrdinalIgnoreCase)) {
					$newVal = $NewRef + $val.Substring($OldRef.Length)
				} else {
					$rep = Invoke-1CSpecReplaceOnString -Text $val -Specs $standardSpecs -NewName $NewName
					if ($rep.ReplacementCount -gt 0) { $newVal = $rep.Text }
				}

				if ($newVal -cne $val) {
					$leaf.InnerText = $newVal
					$total++
				}
			}
		}

		foreach ($attr in @($prop.SelectNodes("descendant-or-self::*/@*"))) {
			if (-not $attr) { continue }
			if ($attr.Prefix -eq 'xmlns' -or $attr.Name -eq 'xmlns' -or $attr.NamespaceURI -eq 'http://www.w3.org/2001/XMLSchema-instance') { continue }
			if ($skipAttrNames.Contains($attr.LocalName)) { continue }
			$aval = $attr.Value.Trim()
			if (-not $aval -or $aval.IndexOf($OldName, [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }

			$newAval = $aval
			if ($aval.Equals($OldRef, [System.StringComparison]::OrdinalIgnoreCase)) {
				$newAval = $NewRef
			} elseif ($aval.StartsWith("$OldRef.", [System.StringComparison]::OrdinalIgnoreCase)) {
				$newAval = $NewRef + $aval.Substring($OldRef.Length)
			} else {
				$repA = Invoke-1CSpecReplaceOnString -Text $aval -Specs $standardSpecs -NewName $NewName
				if ($repA.ReplacementCount -gt 0) { $newAval = $repA.Text }
			}

			if ($newAval -cne $aval) {
				$attr.Value = $newAval
				$total++
			}
		}
	}

	return $total
}

function Set-1CMetaSynonym {
	param(
		[Parameter(Mandatory)][System.Xml.XmlDocument]$Doc,
		[Parameter(Mandatory)][System.Xml.XmlElement]$PropsNode,
		[Parameter(Mandatory)][string]$SynonymText,
		[string]$Lang = "ru"
	)

	$mdNs = "http://v8.1c.ru/8.3/MDClasses"
	$v8Ns = "http://v8.1c.ru/8.1/data/core"

	$synNode = $null
	foreach ($ch in $PropsNode.ChildNodes) {
		if ($ch.NodeType -eq [System.Xml.XmlNodeType]::Element -and $ch.LocalName -eq "Synonym") {
			$synNode = $ch
			break
		}
	}

	if (-not $synNode) {
		$synNode = $Doc.CreateElement("Synonym", $mdNs)
		$nameNode = $null
		foreach ($ch in $PropsNode.ChildNodes) {
			if ($ch.NodeType -eq [System.Xml.XmlNodeType]::Element -and $ch.LocalName -eq "Name") {
				$nameNode = $ch; break
			}
		}
		if ($nameNode) {
			$ws = $Doc.CreateWhitespace("`r`n`t`t`t")
			[void]$PropsNode.InsertAfter($ws, $nameNode)
			[void]$PropsNode.InsertAfter($synNode, $ws)
		} else {
			[void]$PropsNode.PrependChild($synNode)
		}
	}

	# Check if an existing <v8:item> for $Lang is present; if not, preserve the first
	# existing language item instead of inventing a language code not declared in the config.
	$langItem = $null
	$firstItem = $null
	foreach ($it in $synNode.ChildNodes) {
		if ($it.NodeType -ne [System.Xml.XmlNodeType]::Element -or $it.LocalName -ne "item") { continue }
		if (-not $firstItem) { $firstItem = $it }
		foreach ($sub in $it.ChildNodes) {
			if ($sub.NodeType -eq [System.Xml.XmlNodeType]::Element -and $sub.LocalName -eq "lang" -and $sub.InnerText.Trim() -ieq $Lang) {
				$langItem = $it
				break
			}
		}
		if ($langItem) { break }
	}
	if (-not $langItem -and $firstItem) { $langItem = $firstItem }

	if ($langItem) {
		$contentEl = $null
		foreach ($sub in $langItem.ChildNodes) {
			if ($sub.NodeType -eq [System.Xml.XmlNodeType]::Element -and $sub.LocalName -eq "content") {
				$contentEl = $sub; break
			}
		}
		if ($contentEl) {
			$contentEl.InnerText = $SynonymText
		} else {
			$contentEl = $Doc.CreateElement("v8", "content", $v8Ns)
			$contentEl.InnerText = $SynonymText
			[void]$langItem.AppendChild($contentEl)
		}
		return
	}

	# Build canonical multiline <Synonym> block
	$synNode.RemoveAll()
	$synNode.IsEmpty = $false
	[void]$synNode.AppendChild($Doc.CreateWhitespace("`r`n`t`t`t`t"))
	$itemEl = $Doc.CreateElement("v8", "item", $v8Ns)
	[void]$itemEl.AppendChild($Doc.CreateWhitespace("`r`n`t`t`t`t`t"))
	$langEl = $Doc.CreateElement("v8", "lang", $v8Ns)
	$langEl.InnerText = $Lang
	[void]$itemEl.AppendChild($langEl)
	[void]$itemEl.AppendChild($Doc.CreateWhitespace("`r`n`t`t`t`t`t"))
	$contEl = $Doc.CreateElement("v8", "content", $v8Ns)
	$contEl.InnerText = $SynonymText
	[void]$itemEl.AppendChild($contEl)
	[void]$itemEl.AppendChild($Doc.CreateWhitespace("`r`n`t`t`t`t"))
	[void]$synNode.AppendChild($itemEl)
	[void]$synNode.AppendChild($Doc.CreateWhitespace("`r`n`t`t`t"))
}

function Get-1CNewObjectPositionSetting {
	param([string]$CfgDir)
	try {
		if (-not $CfgDir) { $CfgDir = "." }
		$devEnvHelper = Join-Path $PSScriptRoot 'DevEnv.ps1'
		if (Test-Path -LiteralPath $devEnvHelper) {
			. $devEnvHelper
			$devEnvPos = (Get-1CDevEnvValue 'NEW_OBJECT_POSITION')
			if ($devEnvPos) {
				if ($devEnvPos.ToLower() -eq 'byname') { return "byName" }
				return "end"
			}
		}
		# Fallback: .v8-project.json
		$probeDirs = @((Get-Location).ProviderPath, ([System.IO.Path]::GetFullPath($CfgDir)))
		$pj = $null
		foreach ($startDir in $probeDirs) {
			$d = $startDir
			for ($i = 0; $i -lt 20 -and $d; $i++) {
				$cand = Join-Path $d ".v8-project.json"
				if (Test-Path -LiteralPath $cand) { $pj = $cand; break }
				$parent = [System.IO.Path]::GetDirectoryName($d)
				if ($parent -eq $d) { break }
				$d = $parent
			}
			if ($pj) { break }
		}
		if (-not $pj) { return "end" }
		$proj = Get-Content -Raw -Encoding UTF8 $pj | ConvertFrom-Json
		$projDir = [System.IO.Path]::GetDirectoryName($pj)
		$cfgFull = [System.IO.Path]::GetFullPath($CfgDir).TrimEnd('\', '/')
		if ($proj.databases) {
			foreach ($db in $proj.databases) {
				if ($db.configSrc -and $db.newObjectPosition) {
					$src = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($projDir, $db.configSrc)).TrimEnd('\', '/')
					if ($cfgFull -eq $src -or $cfgFull.StartsWith($src + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase)) {
						if ("$($db.newObjectPosition)" -eq "byName") { return "byName" }
						return "end"
					}
				}
			}
		}
		if ("$($proj.newObjectPosition)" -eq "byName") { return "byName" }
		return "end"
	} catch { return "end" }
}

function Compare-1CMetadataNames {
	param([string]$A, [string]$B)
	$keys = @("", "")
	$names = @($A, $B)
	for ($i = 0; $i -lt 2; $i++) {
		$sb = New-Object System.Text.StringBuilder
		foreach ($ch in $names[$i].ToLowerInvariant().ToCharArray()) {
			if ($ch -eq [char]0x0451) { $ch = [char]0x0435 }
			if ([char]::IsDigit($ch)) { [void]$sb.Append('1') }
			elseif ([char]::IsLetter($ch)) { [void]$sb.Append('2') }
			else { [void]$sb.Append('0') }
			[void]$sb.Append($ch)
		}
		$keys[$i] = $sb.ToString()
	}
	$r = [string]::CompareOrdinal($keys[0], $keys[1])
	if ($r -eq 0) { $r = [string]::CompareOrdinal($A, $B) }
	if ($r -lt 0) { return -1 }
	if ($r -gt 0) { return 1 }
	return 0
}

function Register-1CChildObjectInConfigXml {
	param(
		[Parameter(Mandatory)][string]$ConfigXmlPath,
		[Parameter(Mandatory)][string]$ChildTag,
		[Parameter(Mandatory)][string]$ChildName
	)
	if (-not (Test-Path -LiteralPath $ConfigXmlPath)) { return "no-config" }

	$doc = New-Object System.Xml.XmlDocument
	$doc.PreserveWhitespace = $true
	$doc.Load($ConfigXmlPath)
	$nsMgr = New-Object System.Xml.XmlNamespaceManager($doc.NameTable)
	$nsMgr.AddNamespace("md", "http://v8.1c.ru/8.3/MDClasses")
	$childObjects = $doc.SelectSingleNode("//md:Configuration/md:ChildObjects", $nsMgr)
	if (-not $childObjects) { return "no-childobj" }

	foreach ($e in $childObjects.SelectNodes("md:$ChildTag", $nsMgr)) {
		if ($e.InnerText.Trim() -ieq $ChildName) { return "already" }
	}

	$maps = Get-1CMetaTypeMaps
	$childObjectTypes = $maps.ChildObjectOrder
	$orderSensitive = @("CommonAttribute", "Subsystem", "CommandGroup", "Language")

	$configContent = [System.IO.File]::ReadAllText($ConfigXmlPath, (New-Object System.Text.UTF8Encoding($false)))
	if ($configContent.Length -gt 0 -and $configContent[0] -eq [char]0xFEFF) { $configContent = $configContent.Substring(1) }
	$eol = if ($configContent.Contains("`r`n")) { "`r`n" } else { "`n" }
	$escName = [System.Security.SecurityElement]::Escape($ChildName)
	$entry = "<$ChildTag>$escName</$ChildTag>"
	$enc = New-Object System.Text.UTF8Encoding($true)

	$block = [regex]::Match($configContent, '(?s)<ChildObjects\s*>.*?</ChildObjects>')
	if (-not $block.Success) {
		$empty = [regex]::Match($configContent, '<ChildObjects\s*/>')
		if (-not $empty.Success) { return "no-childobj" }
		$replacement = "<ChildObjects>$eol`t`t`t$entry$eol`t`t</ChildObjects>"
		$newContent = $configContent.Substring(0, $empty.Index) + $replacement + $configContent.Substring($empty.Index + $empty.Length)
		[System.IO.File]::WriteAllText($ConfigXmlPath, $newContent, $enc)
		return "added"
	}

	if (($orderSensitive -cnotcontains $ChildTag) -and (Get-1CNewObjectPositionSetting ([System.IO.Path]::GetDirectoryName([System.IO.Path]::GetFullPath($ConfigXmlPath)))) -eq "byName") {
		$lineRx = [regex]"(?m)^([ \t]*)<$ChildTag>([^<]*)</$ChildTag>"
		$m = $lineRx.Match($configContent, $block.Index, $block.Length)
		while ($m.Success) {
			if ((Compare-1CMetadataNames $m.Groups[2].Value $ChildName) -gt 0) {
				$newContent = $configContent.Substring(0, $m.Index) + $m.Groups[1].Value + $entry + $eol + $configContent.Substring($m.Index)
				[System.IO.File]::WriteAllText($ConfigXmlPath, $newContent, $enc)
				return "added"
			}
			$m = $m.NextMatch()
		}
	}

	$closeSame = "</$ChildTag>"
	$blockEnd = $block.Index + $block.Length
	$lastSame = $configContent.LastIndexOf($closeSame, $blockEnd - 1, $block.Length, [System.StringComparison]::Ordinal)
	if ($lastSame -ge 0) {
		$insertAt = $lastSame + $closeSame.Length
		$newContent = $configContent.Substring(0, $insertAt) + "$eol`t`t`t$entry" + $configContent.Substring($insertAt)
	} else {
		$ownIdx = $childObjectTypes.IndexOf($ChildTag)
		$anchor = $null
		if ($ownIdx -ge 0) {
			$typeRx = [regex]"(?m)^([ \t]*)<(\w+)>[^<]*</\2>"
			$tm = $typeRx.Match($configContent, $block.Index, $block.Length)
			while ($tm.Success) {
				$otherIdx = $childObjectTypes.IndexOf($tm.Groups[2].Value)
				if ($otherIdx -gt $ownIdx) { $anchor = $tm; break }
				$tm = $tm.NextMatch()
			}
		}
		if ($anchor) {
			$newContent = $configContent.Substring(0, $anchor.Index) + $anchor.Groups[1].Value + $entry + $eol + $configContent.Substring($anchor.Index)
		} else {
			$closeAt = $configContent.LastIndexOf("</ChildObjects>", $blockEnd - 1, $block.Length, [System.StringComparison]::Ordinal)
			$newContent = $configContent.Substring(0, $closeAt) + "`t$entry$eol`t`t" + $configContent.Substring($closeAt)
		}
	}

	[System.IO.File]::WriteAllText($ConfigXmlPath, $newContent, $enc)
	return "added"
}

function Test-1CChildObjectExistsInConfigXml {
	param(
		[Parameter(Mandatory)][string]$ConfigXmlPath,
		[Parameter(Mandatory)][string]$ChildTag,
		[Parameter(Mandatory)][string]$ChildName
	)
	if (-not (Test-Path -LiteralPath $ConfigXmlPath)) { return $false }
	$doc = New-Object System.Xml.XmlDocument
	$doc.PreserveWhitespace = $true
	$doc.Load($ConfigXmlPath)
	$nsMgr = New-Object System.Xml.XmlNamespaceManager($doc.NameTable)
	$nsMgr.AddNamespace("md", "http://v8.1c.ru/8.3/MDClasses")
	$childObjects = $doc.SelectSingleNode("//md:Configuration/md:ChildObjects", $nsMgr)
	if (-not $childObjects) { return $false }
	foreach ($e in $childObjects.SelectNodes("md:$ChildTag", $nsMgr)) {
		if ($e.InnerText.Trim() -ieq $ChildName) { return $true }
	}
	return $false
}

function Invoke-1CObjectAutoValidate {
	param(
		[Parameter(Mandatory)][string]$ToolsRootDir,
		[Parameter(Mandatory)][string]$ObjectXmlPath,
		[switch]$CheckExistsOnly
	)
	$validateScript = [System.IO.Path]::GetFullPath((Join-Path $ToolsRootDir '1c-meta-validate\scripts\meta-validate.ps1'))
	if (-not (Test-Path -LiteralPath $validateScript -PathType Leaf)) {
		throw "Обязательная автопроверка не может быть выполнена: meta-validate не найден по пути $validateScript. Восстановите навык целиком либо запустите с -NoValidate."
	}
	if ($CheckExistsOnly) { return 0 }
	Write-Host ""
	Write-Host "--- Running meta-validate ---" -ForegroundColor DarkGray
	$psExe = if ($PSVersionTable.PSEdition -eq 'Core' -and -not $IsWindows) { Join-Path $PSHOME 'pwsh' } else { 'powershell.exe' }
	& $psExe -NoProfile -ExecutionPolicy Bypass -File $validateScript -ObjectPath $ObjectXmlPath | Out-Host
	return [int]$LASTEXITCODE
}
