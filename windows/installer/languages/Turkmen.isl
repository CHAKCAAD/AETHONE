; *** Inno Setup version 6.5.0+ Turkmen messages ***
;
; AETHONE (round 32): written for this project — there is no official or
; user-contributed Turkmen translation of Inno Setup. Based on the English
; Default.isl of Inno Setup 6.7.1 (jrsoftware/issrc tag is-6_7_1), every
; message translated to Turkmen (Latin script). Same licence as Inno
; Setup's own message files (see licenses/inno-setup-isl-LICENSE.txt).
;
[LangOptions]
; The following three entries are very important. Be sure to read and
; understand the '[LangOptions] section' topic in the help file.
LanguageName=T<00FC>rkmen<00E7>e
LanguageID=$0442
; LanguageCodePage should always be set if possible, even if this file is Unicode
; For English it's set to zero anyway because English only uses ASCII characters
LanguageCodePage=1250
; If the language you are translating to requires special font faces or
; sizes, uncomment any of the following entries and change them accordingly.
;DialogFontName=
;DialogFontSize=9
;DialogFontBaseScaleWidth=7
;DialogFontBaseScaleHeight=15
;WelcomeFontName=Segoe UI
;WelcomeFontSize=14

[Messages]

; *** Application titles
SetupAppTitle=Gurnama
SetupWindowTitle=Gurnama - %1
UninstallAppTitle=Aýyrmak
UninstallAppFullTitle=%1 aýyrmak

; *** Misc. common
InformationTitle=Maglumat
ConfirmTitle=Tassyklamak
ErrorTitle=Ýalňyşlyk

; *** SetupLdr messages
SetupLdrStartupMessage=Bu %1 programmasyny gurnar. Dowam etmek isleýärsiňizmi?
LdrCannotCreateTemp=Wagtlaýyn faýly döredip bolmady. Gurnama togtadyldy
LdrCannotExecTemp=Wagtlaýyn bukjadaky faýly işledip bolmady. Gurnama togtadyldy
HelpTextNote=

; *** Startup error messages
LastErrorMessage=%1.%n%nÝalňyşlyk %2: %3
SetupFileMissing=%1 faýly gurnama bukjasynda ýok. Meseläni düzediň ýa-da programmanyň täze nusgasyny alyň.
SetupFileCorrupt=Gurnama faýllary zaýalanypdyr. Programmanyň täze nusgasyny alyň.
SetupFileCorruptOrWrongVer=Gurnama faýllary zaýalanypdyr ýa-da Gurnamanyň bu wersiýasy bilen gabat gelenok. Meseläni düzediň ýa-da programmanyň täze nusgasyny alyň.
InvalidParameter=Buýruk setirinde nädogry parametr berildi:%n%n%1
SetupAlreadyRunning=Gurnama eýýäm işleýär.
WindowsVersionNotSupported=Bu programma kompýuteriňizdäki Windows wersiýasyny goldamaýar.
WindowsServicePackRequired=Bu programma %1 Service Pack %2 ýa-da ondan täzesini talap edýär.
NotOnThisPlatform=Bu programma %1 ulgamynda işlemeýär.
OnlyOnThisPlatform=Bu programma diňe %1 ulgamynda işledilmeli.
OnlyOnTheseArchitectures=Bu programmany diňe şu prosessor arhitekturalary üçin niýetlenen Windows wersiýalaryna gurnap bolýar:%n%n%1
WinVersionTooLowError=Bu programma %1 %2 wersiýasyny ýa-da ondan täzesini talap edýär.
WinVersionTooHighError=Bu programmany %1 %2 ýa-da ondan täze wersiýasyna gurnap bolmaýar.
AdminPrivilegesRequired=Bu programmany gurnamak üçin administrator hökmünde girmeli.
PowerUserPrivilegesRequired=Bu programmany gurnamak üçin administrator ýa-da Power Users toparynyň agzasy hökmünde girmeli.
SetupAppRunningError=Gurnama %1 programmasynyň häzir işleýändigini anyklady.%n%nOnuň ähli nusgalaryny ýapyň, soňra dowam etmek üçin OK, çykmak üçin Ýatyr düwmesine basyň.
UninstallAppRunningError=Aýyrma %1 programmasynyň häzir işleýändigini anyklady.%n%nOnuň ähli nusgalaryny ýapyň, soňra dowam etmek üçin OK, çykmak üçin Ýatyr düwmesine basyň.

; *** Startup questions
PrivilegesRequiredOverrideTitle=Gurnama tertibini saýlaň
PrivilegesRequiredOverrideInstruction=Gurnama tertibini saýlaň
PrivilegesRequiredOverrideText1=%1 ähli ulanyjylar üçin (administrator hukuklary gerek) ýa-da diňe siziň üçin gurnalyp bilner.
PrivilegesRequiredOverrideText2=%1 diňe siziň üçin ýa-da ähli ulanyjylar üçin (administrator hukuklary gerek) gurnalyp bilner.
PrivilegesRequiredOverrideAllUsers=&Ähli ulanyjylar üçin gurna
PrivilegesRequiredOverrideAllUsersRecommended=&Ähli ulanyjylar üçin gurna (maslahat berilýär)
PrivilegesRequiredOverrideCurrentUser=Diňe &meniň üçin gurna
PrivilegesRequiredOverrideCurrentUserRecommended=Diňe &meniň üçin gurna (maslahat berilýär)

; *** Misc. errors
ErrorCreatingDir=Gurnama "%1" bukjasyny döredip bilmedi
ErrorTooManyFilesInDir="%1" bukjasynda faýl döredip bolmady, sebäbi onda faýl örän köp

; *** Setup common messages
ExitSetupTitle=Gurnamadan çykmak
ExitSetupMessage=Gurnama tamamlanmady. Häzir çyksaňyz, programma gurnalmaz.%n%nGurnamany tamamlamak üçin ony başga wagt täzeden işledip bilersiňiz.%n%nGurnamadan çykmalymy?
AboutSetupMenuItem=Gurnama &barada...
AboutSetupTitle=Gurnama barada
AboutSetupMessage=%1 wersiýa %2%n%3%n%n%1 baş sahypasy:%n%4
AboutSetupNote=
TranslatorNote=

; *** Buttons
ButtonBack=< &Yza
ButtonNext=&Indiki >
ButtonInstall=&Gurna
ButtonOK=OK
ButtonCancel=Ýatyr
ButtonYes=&Hawa
ButtonYesToAll=Hemmesine h&awa
ButtonNo=&Ýok
ButtonNoToAll=Hemmesine ý&ok
ButtonFinish=&Tamamla
ButtonBrowse=&Gözle...
ButtonWizardBrowse=G&özle...
ButtonNewFolder=&Täze bukja döret

; *** "Select Language" dialog messages
SelectLanguageTitle=Gurnamanyň dilini saýlaň
SelectLanguageLabel=Gurnama wagtynda ulanyljak dili saýlaň.

; *** Common wizard text
ClickNext=Dowam etmek üçin Indiki, Gurnamadan çykmak üçin Ýatyr düwmesine basyň.
BeveledLabel=
BrowseDialogTitle=Bukja gözle
BrowseDialogLabel=Aşakdaky sanawdan bukja saýlaň, soňra OK düwmesine basyň.
NewFolderName=Täze bukja

; *** "Welcome" wizard page
WelcomeLabel1=[name] Gurnama Ussasyna hoş geldiňiz
WelcomeLabel2=Bu [name/ver] programmasyny kompýuteriňize gurnar.%n%nDowam etmezden öň beýleki ähli programmalary ýapmagyňyz maslahat berilýär.

; *** "Password" wizard page
WizardPassword=Açar söz
PasswordLabel1=Bu gurnama açar söz bilen goralýar.
PasswordLabel3=Açar sözi giriziň, soňra dowam etmek üçin Indiki düwmesine basyň. Açar sözlerde baş we setir harplar tapawutlanýar.
PasswordEditLabel=&Açar söz:
IncorrectPassword=Giren açar sözüňiz nädogry. Täzeden synanyşyň.

; *** "License Agreement" wizard page
WizardLicense=Ygtyýarnama ylalaşygy
LicenseLabel=Dowam etmezden öň aşakdaky möhüm maglumaty okaň.
LicenseLabel3=Aşakdaky Ygtyýarnama ylalaşygyny okaň. Gurnamany dowam etmezden öň bu ylalaşygyň şertlerini kabul etmeli.
LicenseAccepted=Ylalaşygy &kabul edýärin
LicenseNotAccepted=Ylalaşygy kabul &etmeýärin

; *** "Information" wizard pages
WizardInfoBefore=Maglumat
InfoBeforeLabel=Dowam etmezden öň aşakdaky möhüm maglumaty okaň.
InfoBeforeClickLabel=Gurnamany dowam etmäge taýýar bolanyňyzda Indiki düwmesine basyň.
WizardInfoAfter=Maglumat
InfoAfterLabel=Dowam etmezden öň aşakdaky möhüm maglumaty okaň.
InfoAfterClickLabel=Gurnamany dowam etmäge taýýar bolanyňyzda Indiki düwmesine basyň.

; *** "User Information" wizard page
WizardUserInfo=Ulanyjy maglumaty
UserInfoDesc=Maglumatyňyzy giriziň.
UserInfoName=&Ulanyjy ady:
UserInfoOrg=&Gurama:
UserInfoSerial=&Hatar belgisi:
UserInfoNameRequired=Bir at girizmeli.

; *** "Select Destination Location" wizard page
WizardSelectDir=Gurnama ýerini saýlaň
SelectDirDesc=[name] nirä gurnalmaly?
SelectDirLabel3=Gurnama [name] programmasyny aşakdaky bukja gurnar.
SelectDirBrowseLabel=Dowam etmek üçin Indiki düwmesine basyň. Başga bukja saýlamak isleseňiz, Gözle düwmesine basyň.
DiskSpaceGBLabel=Diskde azyndan [gb] GB boş ýer gerek.
DiskSpaceMBLabel=Diskde azyndan [mb] MB boş ýer gerek.
CannotInstallToNetworkDrive=Gurnama tor diskine gurnap bilmeýär.
CannotInstallToUNCPath=Gurnama UNC ýoluna gurnap bilmeýär.
InvalidPath=Disk harpy bilen doly ýoly girizmeli, mysal üçin:%n%nC:\APP%n%nýa-da şu görnüşdäki UNC ýoluny:%n%n\\server\share
InvalidDrive=Saýlan diskiňiz ýa-da UNC paýlaşygyňyz ýok ýa-da elýeterli däl. Başgasyny saýlaň.
DiskSpaceWarningTitle=Diskde ýer ýeterlik däl
DiskSpaceWarning=Gurnama üçin azyndan %1 KB boş ýer gerek, ýöne saýlanan diskde diňe %2 KB bar.%n%nŞonda-da dowam etmek isleýärsiňizmi?
DirNameTooLong=Bukjanyň ady ýa-da ýoly gaty uzyn.
InvalidDirName=Bukjanyň ady nädogry.
BadDirName32=Bukja atlarynda aşakdaky nyşanlaryň hiç biri bolup bilmeýär:%n%n%1
DirExistsTitle=Bukja bar
DirExists=Şu bukja:%n%n%1%n%neýýäm bar. Şonda-da şol bukja gurnamak isleýärsiňizmi?
DirDoesntExistTitle=Bukja ýok
DirDoesntExist=Şu bukja:%n%n%1%n%nýok. Bukja döredilsinmi?

; *** "Select Components" wizard page
WizardSelectComponents=Bölekleri saýlaň
SelectComponentsDesc=Haýsy bölekler gurnalmaly?
SelectComponentsLabel2=Gurnamak isleýän bölekleriňizi saýlaň; gurnamak islemeýänleriňizden belgini aýyryň. Dowam etmäge taýýar bolanyňyzda Indiki düwmesine basyň.
FullInstallation=Doly gurnama
; if possible don't translate 'Compact' as 'Minimal' (I mean 'Minimal' in your language)
CompactInstallation=Ykjam gurnama
CustomInstallation=Saýlama gurnama
NoUninstallWarningTitle=Bölekler bar
NoUninstallWarning=Gurnama aşakdaky bölekleriň kompýuteriňizde eýýäm gurnalandygyny anyklady:%n%n%1%n%nBu bölekleriň saýlawyny aýyrmak olary aýyrmaz.%n%nŞonda-da dowam etmek isleýärsiňizmi?
ComponentSize1=%1 KB
ComponentSize2=%1 MB
ComponentsDiskSpaceGBLabel=Häzirki saýlaw üçin diskde azyndan [gb] GB ýer gerek.
ComponentsDiskSpaceMBLabel=Häzirki saýlaw üçin diskde azyndan [mb] MB ýer gerek.

; *** "Select Additional Tasks" wizard page
WizardSelectTasks=Goşmaça işleri saýlaň
SelectTasksDesc=Haýsy goşmaça işler ýerine ýetirilmeli?
SelectTasksLabel2=[name] gurnalýan wagty Gurnamanyň ýerine ýetirmegini isleýän goşmaça işleriňizi saýlaň, soňra Indiki düwmesine basyň.

; *** "Select Start Menu Folder" wizard page
WizardSelectProgramGroup=Başla menýusynyň bukjasyny saýlaň
SelectStartMenuFolderDesc=Gurnama programmanyň gysga ýollaryny nirede ýerleşdirmeli?
SelectStartMenuFolderLabel3=Gurnama programmanyň gysga ýollaryny Başla menýusynyň aşakdaky bukjasynda döreder.
SelectStartMenuFolderBrowseLabel=Dowam etmek üçin Indiki düwmesine basyň. Başga bukja saýlamak isleseňiz, Gözle düwmesine basyň.
MustEnterGroupName=Bukjanyň adyny girizmeli.
GroupNameTooLong=Bukjanyň ady ýa-da ýoly gaty uzyn.
InvalidGroupName=Bukjanyň ady nädogry.
BadGroupName=Bukjanyň adynda aşakdaky nyşanlaryň hiç biri bolup bilmeýär:%n%n%1
NoProgramGroupCheck2=Başla menýusynda bukja &döretme

; *** "Ready to Install" wizard page
WizardReady=Gurnamaga taýýar
ReadyLabel1=Gurnama indi [name] programmasyny kompýuteriňize gurnamaga taýýar.
ReadyLabel2a=Gurnamany dowam etmek üçin Gurna, sazlamalary gözden geçirmek ýa-da üýtgetmek üçin Yza düwmesine basyň.
ReadyLabel2b=Gurnamany dowam etmek üçin Gurna düwmesine basyň.
ReadyMemoUserInfo=Ulanyjy maglumaty:
ReadyMemoDir=Gurnama ýeri:
ReadyMemoType=Gurnamanyň görnüşi:
ReadyMemoComponents=Saýlanan bölekler:
ReadyMemoGroup=Başla menýusynyň bukjasy:
ReadyMemoTasks=Goşmaça işler:

; *** TDownloadWizardPage wizard page and DownloadTemporaryFile
DownloadingLabel2=Faýllar ýüklenýär...
ButtonStopDownload=Ýüklemäni &togtat
StopDownload=Ýüklemäni togtatmak isleýändigiňize ynanýarsyňyzmy?
ErrorDownloadAborted=Ýükleme togtadyldy
ErrorDownloadFailed=Ýükleme başa barmady: %1 %2
ErrorDownloadSizeFailed=Ölçegi alyp bolmady: %1 %2
ErrorProgress=Nädogry öňe gidişlik: %1 / %2
ErrorFileSize=Nädogry faýl ölçegi: garaşylan %1, tapylan %2

; *** TExtractionWizardPage wizard page and ExtractArchive
ExtractingLabel=Faýllar çykarylýar...
ButtonStopExtraction=Çykarmany &togtat
StopExtraction=Çykarmany togtatmak isleýändigiňize ynanýarsyňyzmy?
ErrorExtractionAborted=Çykarma togtadyldy
ErrorExtractionFailed=Çykarma başa barmady: %1

; *** Archive extraction failure details
ArchiveIncorrectPassword=Açar söz nädogry
ArchiveIsCorrupted=Arhiw zaýalanypdyr
ArchiveUnsupportedFormat=Arhiwiň formaty goldanmaýar

; *** "Preparing to Install" wizard page
WizardPreparing=Gurnama taýýarlanylýar
PreparingDesc=Gurnama [name] programmasyny kompýuteriňize gurnamaga taýýarlanýar.
PreviousInstallNotCompleted=Öňki programmanyň gurnalmagy/aýrylmagy tamamlanmady. Şol gurnamany tamamlamak üçin kompýuteriňizi täzeden işletmeli.%n%nKompýuteriňizi täzeden işledeniňizden soň, [name] gurnamasyny tamamlamak üçin Gurnamany täzeden işlediň.
CannotContinue=Gurnama dowam edip bilmeýär. Çykmak üçin Ýatyr düwmesine basyň.
ApplicationsFound=Aşakdaky programmalar Gurnamanyň täzelemeli faýllaryny ulanýar. Gurnama bu programmalary awtomatik ýapmaga rugsat bermegiňiz maslahat berilýär.
ApplicationsFound2=Aşakdaky programmalar Gurnamanyň täzelemeli faýllaryny ulanýar. Gurnama bu programmalary awtomatik ýapmaga rugsat bermegiňiz maslahat berilýär. Gurnama tamamlanandan soň, Gurnama bu programmalary täzeden işletmäge synanyşar.
CloseApplications=Programmalary &awtomatik ýap
DontCloseApplications=Programmalary &ýapma
ErrorCloseApplications=Gurnama ähli programmalary awtomatik ýapyp bilmedi. Dowam etmezden öň Gurnamanyň täzelemeli faýllaryny ulanýan ähli programmalary ýapmagyňyz maslahat berilýär.
PrepareToInstallNeedsRestart=Gurnama kompýuteriňizi täzeden işletmeli. Kompýuteriňizi täzeden işledeniňizden soň, [name] gurnamasyny tamamlamak üçin Gurnamany täzeden işlediň.%n%nHäzir täzeden işletmek isleýärsiňizmi?

; *** "Installing" wizard page
WizardInstalling=Gurnalýar
InstallingLabel=Gurnama [name] programmasyny kompýuteriňize gurnaýança garaşyň.

; *** "Setup Completed" wizard page
FinishedHeadingLabel=[name] Gurnama Ussasy tamamlanýar
FinishedLabelNoIcons=Gurnama [name] programmasyny kompýuteriňize gurnap tamamlady.
FinishedLabel=Gurnama [name] programmasyny kompýuteriňize gurnap tamamlady. Programmany gurnalan gysga ýollary saýlap işledip bilersiňiz.
ClickFinish=Gurnamadan çykmak üçin Tamamla düwmesine basyň.
FinishedRestartLabel=[name] gurnamasyny tamamlamak üçin Gurnama kompýuteriňizi täzeden işletmeli. Häzir täzeden işletmek isleýärsiňizmi?
FinishedRestartMessage=[name] gurnamasyny tamamlamak üçin Gurnama kompýuteriňizi täzeden işletmeli.%n%nHäzir täzeden işletmek isleýärsiňizmi?
ShowReadmeCheck=Hawa, README faýlyny görmek isleýärin
YesRadio=&Hawa, kompýuteri häzir täzeden işlet
NoRadio=&Ýok, kompýuteri soňra özüm täzeden işlederin
; used for example as 'Run MyProg.exe'
RunEntryExec=%1 işlet
; used for example as 'View Readme.txt'
RunEntryShellExec=%1 gör

; *** "Setup Needs the Next Disk" stuff
ChangeDiskTitle=Gurnama indiki diski talap edýär
SelectDiskLabel2=%1-nji diski salyň we OK düwmesine basyň.%n%nBu diskdäki faýllar aşakda görkezilenden başga bukjada tapylyp bilinse, dogry ýoly giriziň ýa-da Gözle düwmesine basyň.
PathLabel=&Ýol:
FileNotInDir2="%1" faýly "%2" içinde tapylmady. Dogry diski salyň ýa-da başga bukja saýlaň.
SelectDirectoryLabel=Indiki diskiň ýerleşýän ýerini görkeziň.

; *** Installation phase messages
SetupAborted=Gurnama tamamlanmady.%n%nMeseläni düzediň we Gurnamany täzeden işlediň.
AbortRetryIgnoreSelectAction=Hereketi saýlaň
AbortRetryIgnoreRetry=&Täzeden synanyş
AbortRetryIgnoreIgnore=Ýalňyşlyga üns berme we &dowam et
AbortRetryIgnoreCancel=Gurnamany ýatyr
RetryCancelSelectAction=Hereketi saýlaň
RetryCancelRetry=&Täzeden synanyş
RetryCancelCancel=Ýatyr

; *** Installation status messages
StatusClosingApplications=Programmalar ýapylýar...
StatusCreateDirs=Bukjalar döredilýär...
StatusExtractFiles=Faýllar çykarylýar...
StatusDownloadFiles=Faýllar ýüklenýär...
StatusCreateIcons=Gysga ýollar döredilýär...
StatusCreateIniEntries=INI ýazgylary döredilýär...
StatusCreateRegistryEntries=Reýestr ýazgylary döredilýär...
StatusRegisterFiles=Faýllar hasaba alynýar...
StatusSavingUninstall=Aýyrma maglumaty saklanylýar...
StatusRunProgram=Gurnama tamamlanýar...
StatusRestartingApplications=Programmalar täzeden işledilýär...
StatusRollback=Üýtgeşmeler yzyna gaýtarylýar...

; *** Misc. errors
ErrorInternal2=Içki ýalňyşlyk: %1
ErrorFunctionFailedNoCode=%1 başa barmady
ErrorFunctionFailed=%1 başa barmady; kod %2
ErrorFunctionFailedWithMessage=%1 başa barmady; kod %2.%n%3
ErrorExecutingProgram=Faýly işledip bolmady:%n%1

; *** Registry errors
ErrorRegOpenKey=Reýestr açaryny açmakda ýalňyşlyk:%n%1\%2
ErrorRegCreateKey=Reýestr açaryny döretmekde ýalňyşlyk:%n%1\%2
ErrorRegWriteKey=Reýestr açaryna ýazmakda ýalňyşlyk:%n%1\%2

; *** INI errors
ErrorIniEntry="%1" faýlynda INI ýazgysyny döretmekde ýalňyşlyk.

; *** File copying errors
FileAbortRetryIgnoreSkipNotRecommended=Bu faýly &geç (maslahat berilmeýär)
FileAbortRetryIgnoreIgnoreNotRecommended=Ýalňyşlyga üns berme we &dowam et (maslahat berilmeýär)
SourceIsCorrupted=Çeşme faýl zaýalanypdyr
SourceDoesntExist="%1" çeşme faýly ýok
SourceVerificationFailed=Çeşme faýly barlap bolmady: %1
VerificationSignatureDoesntExist="%1" gol faýly ýok
VerificationSignatureInvalid="%1" gol faýly nädogry
VerificationKeyNotFound="%1" gol faýly näbelli açary ulanýar
VerificationFileNameIncorrect=Faýlyň ady nädogry
VerificationFileTagIncorrect=Faýlyň belligi nädogry
VerificationFileSizeIncorrect=Faýlyň ölçegi nädogry
VerificationFileHashIncorrect=Faýlyň heşi nädogry
ExistingFileReadOnly2=Bar bolan faýly çalşyp bolmady, sebäbi ol diňe okamak üçin bellenipdir.
ExistingFileReadOnlyRetry=Diňe okamak aýratynlygyny &aýyr we täzeden synanyş
ExistingFileReadOnlyKeepExisting=Bar bolan faýly &sakla
ErrorReadingExistingDest=Bar bolan faýly okamaga synanyşylanda ýalňyşlyk ýüze çykdy:
FileExistsSelectAction=Hereketi saýlaň
FileExists2=Faýl eýýäm bar.
FileExistsOverwriteExisting=Bar bolan faýlyň &üstüne ýaz
FileExistsKeepExisting=Bar bolan faýly &sakla
FileExistsOverwriteOrKeepAll=Indiki gapma-garşylyklar üçin-de &şeýle et
ExistingFileNewerSelectAction=Hereketi saýlaň
ExistingFileNewer2=Bar bolan faýl Gurnamanyň gurnamaga synanyşýan faýlyndan täze.
ExistingFileNewerOverwriteExisting=Bar bolan faýlyň &üstüne ýaz
ExistingFileNewerKeepExisting=Bar bolan faýly &sakla (maslahat berilýär)
ExistingFileNewerOverwriteOrKeepAll=Indiki gapma-garşylyklar üçin-de &şeýle et
ErrorChangingAttr=Bar bolan faýlyň aýratynlyklaryny üýtgetmäge synanyşylanda ýalňyşlyk ýüze çykdy:
ErrorCreatingTemp=Gurnama bukjasynda faýl döretmäge synanyşylanda ýalňyşlyk ýüze çykdy:
ErrorReadingSource=Çeşme faýly okamaga synanyşylanda ýalňyşlyk ýüze çykdy:
ErrorCopying=Faýly göçürmäge synanyşylanda ýalňyşlyk ýüze çykdy:
ErrorDownloading=Faýly ýüklemäge synanyşylanda ýalňyşlyk ýüze çykdy:
ErrorExtracting=Arhiwi çykarmaga synanyşylanda ýalňyşlyk ýüze çykdy:
ErrorReplacingExistingFile=Bar bolan faýly çalyşmaga synanyşylanda ýalňyşlyk ýüze çykdy:
ErrorRestartReplace=RestartReplace başa barmady:
ErrorRenamingTemp=Gurnama bukjasyndaky faýlyň adyny üýtgetmäge synanyşylanda ýalňyşlyk ýüze çykdy:
ErrorRegisterServer=DLL/OCX hasaba alyp bolmady: %1
ErrorRegSvr32Failed=RegSvr32 %1 çykyş kody bilen başa barmady
ErrorRegisterTypeLib=Görnüşler kitaphanasyny hasaba alyp bolmady: %1

; *** Uninstall display name markings
; used for example as 'My Program (32-bit)'
UninstallDisplayNameMark=%1 (%2)
; used for example as 'My Program (32-bit, All users)'
UninstallDisplayNameMarks=%1 (%2, %3)
UninstallDisplayNameMark32Bit=32-bit
UninstallDisplayNameMark64Bit=64-bit
UninstallDisplayNameMarkAllUsers=Ähli ulanyjylar
UninstallDisplayNameMarkCurrentUser=Häzirki ulanyjy

; *** Post-installation errors
ErrorOpeningReadme=README faýlyny açmaga synanyşylanda ýalňyşlyk ýüze çykdy.
ErrorRestartingComputer=Gurnama kompýuteri täzeden işledip bilmedi. Muny el bilen ediň.

; *** Uninstaller messages
UninstallNotFound="%1" faýly ýok. Aýryp bolmaýar.
UninstallOpenError="%1" faýlyny açyp bolmady. Aýryp bolmaýar
UninstallUnsupportedVer="%1" aýyrma žurnal faýly aýyryjynyň bu wersiýasynyň tanamaýan formatynda. Aýryp bolmaýar
UninstallUnknownEntry=Aýyrma žurnalynda näbelli ýazgy (%1) duş geldi
ConfirmUninstall=%1 programmasyny we onuň ähli böleklerini doly aýyrmak isleýändigiňize ynanýarsyňyzmy?
UninstallOnlyOnWin64=Bu gurnamany diňe 64-bit Windows-da aýryp bolýar.
OnlyAdminCanUninstall=Bu gurnamany diňe administrator hukuklary bolan ulanyjy aýryp biler.
UninstallStatusLabel=%1 kompýuteriňizden aýrylýança garaşyň.
UninstalledAll=%1 kompýuteriňizden üstünlikli aýryldy.
UninstalledMost=%1 aýrylyp tamamlandy.%n%nKäbir elementleri aýryp bolmady. Olary el bilen aýryp bilersiňiz.
UninstalledAndNeedsRestart=%1 aýrylmagyny tamamlamak üçin kompýuteriňizi täzeden işletmeli.%n%nHäzir täzeden işletmek isleýärsiňizmi?
UninstallDataCorrupted="%1" faýly zaýalanypdyr. Aýryp bolmaýar

; *** Uninstallation phase messages
ConfirmDeleteSharedFileTitle=Umumy faýl aýrylsynmy?
ConfirmDeleteSharedFile2=Ulgam aşakdaky umumy faýlyň indi hiç bir programma tarapyndan ulanylmaýandygyny görkezýär. Aýyrmanyň bu umumy faýly aýyrmagyny isleýärsiňizmi?%n%nEger käbir programmalar bu faýly henizem ulanýan bolsa we ol aýrylsa, şol programmalar dogry işlemezligi mümkin. Ynamyňyz ýok bolsa, Ýok düwmesini saýlaň. Faýly ulgamda galdyrmak hiç hili zyýan ýetirmez.
SharedFileNameLabel=Faýlyň ady:
SharedFileLocationLabel=Ýerleşýän ýeri:
WizardUninstalling=Aýyrmanyň ýagdaýy
StatusUninstalling=%1 aýrylýar...

; *** Shutdown block reasons
ShutdownBlockReasonInstallingApp=%1 gurnalýar.
ShutdownBlockReasonUninstallingApp=%1 aýrylýar.

; The custom messages below aren't used by Setup itself, but if you make
; use of them in your scripts, you'll want to translate them.

[CustomMessages]

NameAndVersion=%1 wersiýa %2
AdditionalIcons=Goşmaça gysga ýollar:
CreateDesktopIcon=&Iş stolunda gysga ýol döret
CreateQuickLaunchIcon=&Çalt işletmek gysga ýoluny döret
ProgramOnTheWeb=%1 internetde
UninstallProgram=%1 aýyr
LaunchProgram=%1 işlet
AssocFileExtension=%1 programmasyny %2 faýl giňeltmesi bilen &baglanyşdyr
AssocingFileExtension=%1 programmasy %2 faýl giňeltmesi bilen baglanyşdyrylýar...
AutoStartProgramGroupDescription=Awtomatik başlamak:
AutoStartProgram=%1 awtomatik başlat
AddonHostProgramNotFound=%1 saýlan bukjaňyzda tapylmady.%n%nŞonda-da dowam etmek isleýärsiňizmi?
