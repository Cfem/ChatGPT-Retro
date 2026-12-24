#import "LocalizationManager.h"

NSString *const kLanguageDidChangeNotification = @"AppLanguageDidChangeNotification";
static NSString *const kAppLanguageDefaultsKey = @"AppSelectedLanguageSetting";

@interface LocalizationManager ()
@property (nonatomic, strong) NSDictionary *trDict;
@property (nonatomic, strong) NSDictionary *enDict;
@end

@implementation LocalizationManager

+ (instancetype)sharedManager {
    static LocalizationManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[LocalizationManager alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _selectedLanguage = [[NSUserDefaults standardUserDefaults] integerForKey:kAppLanguageDefaultsKey];
        [self setupDictionaries];
    }
    return self;
}

- (void)setSelectedLanguage:(AppLanguage)selectedLanguage {
    _selectedLanguage = selectedLanguage;
    [[NSUserDefaults standardUserDefaults] setInteger:selectedLanguage forKey:kAppLanguageDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:kLanguageDidChangeNotification object:nil];
}

- (BOOL)isTurkish {
    if (self.selectedLanguage == AppLanguageTurkish) return YES;
    if (self.selectedLanguage == AppLanguageEnglish) return NO;

    // Otomatik: Cihazın tercih edilen ilk diline bak
    NSArray *langs = [NSLocale preferredLanguages];
    NSString *current = langs.firstObject ?: @"en";
    return [current hasPrefix:@"tr"];
}

- (NSArray<NSDictionary *> *)availableLanguages {
    return @[
        @{ @"code": @(AppLanguageAuto),    @"key": @"lang_auto" },
        @{ @"code": @(AppLanguageTurkish), @"key": @"lang_tr" },
        @{ @"code": @(AppLanguageEnglish), @"key": @"lang_en" }
    ];
}

- (NSString *)displayNameForLanguage:(AppLanguage)lang {
    for (NSDictionary *d in [self availableLanguages]) {
        if ([d[@"code"] integerValue] == lang) {
            return [self stringForKey:d[@"key"]];
        }
    }
    return @"Unknown";
}

- (void)setupDictionaries {
    _trDict = @{
        @"app_title": @"ChatGPT",
        @"sidebar_chats": @"☰ Sohbetler",
        @"settings_title": @"Ayarlar",
        @"new_chat_button": @"+ Yeni Sohbet",
        @"new_chat_title": @"Yeni Sohbet",
        @"input_placeholder": @"Mesajınızı yazın...",
        @"send_button": @"Gönder",
        @"save_button": @"Kaydet",
        @"close_button": @"Kapat",
        @"saved_alert_title": @"Kaydedildi",
        @"saved_alert_msg": @"Ayarlar başarıyla kaydedildi!",
        @"ok_button": @"Tamam",
        @"cancel_button": @"Vazgeç",
        @"delete_button": @"Sil",
        @"history_title": @"Geçmiş Sohbetler",
        @"msg_count_format": @"%lu mesaj • %@",
        @"section_siwc": @"CHATGPT İLE GİRİŞ YAP (HESAP / PLAN)",
        @"section_model": @"CHATGPT MODELİ",
        @"section_instructions": @"ÖZEL SİSTEM TALİMATI VE BELLEK",
        @"section_apikey": @"OPENAI API ANAHTARI",
        @"section_account_login": @"HESAP VE GİRİŞ AYARLARI",
        @"account_login_menu_row": @"Giriş ve Hesap (ChatGPT / API Key)",
        @"models_screen_title": @"ChatGPT Modelleri",
        @"section_language": @"DİL SEÇENEĞİ",
        @"section_system": @"SİSTEM BİLGİSİ",
        @"language_label": @"Uygulama Dili",
        @"siwc_login_btn": @"ChatGPT ile Devam Et (Safari/QR)",
        @"siwc_manual_btn": @"Doğrulama Linkini Manuel Yapıştır",
        @"siwc_connected": @"Bağlandı",
        @"siwc_status": @"Durum",
        @"siwc_enabled": @"ChatGPT plan kullanımı devrede",
        @"siwc_identity_only": @"Yalnızca kimlik",
        @"siwc_manage": @"Kullanımı Yönet (chatgpt.com)",
        @"siwc_disconnect": @"Hesap Bağlantısını Kes",
        @"fetch_models_btn": @"Modelleri Canlı Güncelle",
        @"fetching_models": @"Modeller taranıyor...",
        @"lang_auto": @"Otomatik (Cihaz Dili)",
        @"lang_tr": @"Türkçe",
        @"lang_en": @"English",
        @"instructions_placeholder": @"ChatGPT'nin sizi nasıl tanımasını istediğinizi ve bağlamı buraya yazın...",
        @"instructions_footer": @"Aktif (işaretli) sistem talimatları tüm sohbetlere otomatik eklenir. İstediğinizi ekleyip çıkarabilir veya solundaki tiki kapatabilirsiniz.",
        @"add_prompt_button": @"+ Yeni Talimat Ekle",
        @"add_prompt_title": @"Yeni Sistem Talimatı",
        @"edit_prompt_title": @"Talimatı Düzenle",
        @"prompt_delete_confirm_title": @"Talimatı Sil",
        @"prompt_delete_confirm_msg": @"Bu özel talimat silinecektir. Emin misiniz?",
        @"prompt_title_placeholder": @"Başlık",
        @"prompt_content_placeholder": @"Gövde",
        @"welcome_msg": @"ChatGPT Retro'ya Hoş Geldiniz!\n\nBu uygulama iOS 8+ iDevice cihazlarda resmi OpenAI modelleriyle doğrudan sohbet etmeniz için hazırlandı.\n\nSol üstteki 'Sohbetler' menüsünden geçmiş konuşmalarınıza ulaşabilir, sağ üstteki dişli simgesinden ayarları açabilirsiniz.",
        @"auth_prompt_title": @"Giriş Yapılması Gerekli",
        @"auth_prompt_msg": @"ChatGPT ile konuşabilmek için ChatGPT hesabınızla giriş yapabilir veya Ayarlar'dan API Anahtarı girebilirsiniz.",
        @"auth_prompt_login": @"ChatGPT ile Giriş Yap",
        @"wifi_scan": @"Telefonda dönüş adresini kopyaladıktan sonra bu ikinci QR kodunu tarayın.",
        @"wifi_help": @"Yalnızca güvenilir Wi-Fi ağında kullanın. Yerel sayfaya bağlantıyı yapıştırınca iPad’e otomatik gönderilir. Yerel aktarım HTTP üzerinden yapılır.",
        @"wifi_missing": @"Özel bir Wi-Fi ağına bağlanıp giriş ekranını yeniden açın.",
        @"jwks_error": @"OpenAI imza anahtarları alınamadı.",
        @"identity_error": @"OpenAI kimlik belirtecinin imzası, süresi veya kimlik alanları doğrulanamadı.",
        @"exchange_error": @"Giriş kodu oturuma dönüştürülemedi. Yeni QR koduyla tekrar deneyin.",
        @"callback_error": @"Dönüş bağlantısında kod veya istemci kimliği eksik ya da farklı. Girişi yeniden başlatın.",
        @"switch_account": @"Hesap veya Çalışma Alanı Seç",
        @"new_workspace": @"Yeni Hesap veya Çalışma Alanı",
        @"enable_plan": @"Plan Kullanımına İzin Ver",
        @"invalid_callback": @"Bu bağlantı geçersiz veya süresi dolmuş. Son QR koduna ait tam bağlantıyı yapıştırın ya da giriş ekranını yeniden açın.",
        @"plan_missing": @"Plan izni yok. Hesap ayarlarından izin verin veya bağlantıyı kesip API anahtarınızı kullanın.",
        @"workspace_error": @"Hesap doğrulanamadı. Girişi yeniden başlatın. Çalışma alanını değiştirmek için Yeni Hesap veya Çalışma Alanı seçeneğini kullanın.",
        @"plan_ineligible": @"Seçilen hesap veya çalışma alanı plan kullanımına uygun değil. Başka bir çalışma alanı seçin.",
        @"plan_unavailable": @"Çalışma alanı bilgilerine şu an erişilemiyor. Daha sonra tekrar deneyin.",
        @"incomplete": @"Yanıt tamamlanamadı. Lütfen yeniden deneyin.",
        @"storage_error": @"Oturum Anahtar Zinciri’ne kaydedilemedi. Cihaz kilidini ve uygulama imzasını kontrol edin.",
        @"limit_error": @"Kullanım sınırına ulaşıldı. Hesap ayarlarında Kullanımı Yönet bölümünü açın.",
        @"auth_prompt_settings": @"Ayarları Aç",
        @"auth_status_ready": @" [Hazır]",
        @"auth_status_need_login": @" [Giriş Gerekli]",
        @"auth_status_plan": @" [ChatGPT Planı]",
        @"qr_step1_desc": @"1. iPhone veya modern cihazınızın kamerasıyla bu QR kodu okutup giriş yapın:",
        @"qr_copy_link": @"Giriş Linkini Panoya Kopyala",
        @"qr_step2_desc": @"2. Telefonda bağlantı hatası beklenir. 127.0.0.1 adresinin tamamını kopyalayın. Yukarıdaki Wi-Fi düğmesine dokunun veya buraya yapıştırın.",
        @"qr_paste_btn": @"Panodan Yapıştır ve Girişi Tamamla",
        @"qr_safari_btn": @"iPad Safari'sinde Doğrudan Aç",
        @"model_label": @"Model",
        @"apikey_label": @"API Anahtarı",
        @"host_id_label": @"Cihaz Kimliği",
        @"version_label": @"Sürüm",
        @"section_capabilities": @"MODEL EK ÖZELLİKLERİ VE ARAÇLAR",
        @"cap_reasoning_effort": @"Düşünme Eforu (Reasoning)",
        @"cap_reasoning_summary": @"Düşünme Özeti (Summary)",
        @"cap_web_search": @"Canlı İnternet Araması",
        @"cap_code_interpreter": @"Python Kod Yorumlayıcı",
        @"cap_temperature": @"Yaratıcılık (Temperature)",
        @"effort_none": @"Yok (None)",
        @"effort_minimal": @"Minimal",
        @"effort_low": @"Düşük (Low)",
        @"effort_medium": @"Orta (Medium)",
        @"effort_high": @"Yüksek (High)",
        @"effort_xhigh": @"Çok Yüksek (xHigh)",
        @"effort_max": @"Maksimum (Max)",
        @"section_advanced": @"İLERİ SEVİYE AYARLAR",
        @"adv_screen_title": @"İleri Seviye Ayarlar",
        @"adv_menu_row": @"Maliyet ve Hafıza Optimizasyonu",
        @"advanced_footer": @"Bu ayarlar OpenAI API isteklerindeki girdi tokenlarını azaltarak harcamalarınızı ciddi oranda düşürür.",
        @"adv_prompt_caching_title": @"Prompt Caching",
        @"adv_prompt_caching_desc": @"Sistem talimatlarını ve geçmişi önbelleğe alarak OpenAI'ın %50-%80 indirimli tarifesini tetikler.",
        @"adv_truncate_assistant_title": @"Asistan Yanıtlarını Kırp",
        @"adv_truncate_assistant_desc": @"Geçmişteki uzun asistan mesajlarının orta kısmını kırparak gereksiz token gönderimini engeller.",
        @"adv_token_counter_title": @"Geçmiş Tur Limiti",
        @"adv_token_counter_desc": @"Modele gönderilecek geriye dönük mesaj sayısını sınırlar. Düşük değerler maliyeti önemli ölçüde azaltır.",
        @"turns_count_format": @"Son %ld Mesaj",
        @"adv_keyword_filtering_title": @"Anahtar Kelime Filtreleme",
        @"adv_keyword_filtering_desc": @"Yeni sorunuzla ortak kelimeler içeren geçmiş mesajları seçer, ilgisiz turları göndermez."
    };

    _enDict = @{
        @"app_title": @"ChatGPT",
        @"sidebar_chats": @"☰ Chats",
        @"settings_title": @"Settings",
        @"new_chat_button": @"+ New Chat",
        @"new_chat_title": @"New Chat",
        @"input_placeholder": @"Type a message...",
        @"send_button": @"Send",
        @"save_button": @"Save",
        @"close_button": @"Close",
        @"saved_alert_title": @"Saved",
        @"saved_alert_msg": @"Settings successfully saved!",
        @"ok_button": @"OK",
        @"cancel_button": @"Cancel",
        @"delete_button": @"Delete",
        @"history_title": @"Chat History",
        @"msg_count_format": @"%lu messages • %@",
        @"section_siwc": @"SIGN IN WITH CHATGPT (PLAN USAGE)",
        @"section_model": @"CHATGPT MODEL",
        @"section_instructions": @"CUSTOM SYSTEM INSTRUCTIONS & MEMORY",
        @"section_apikey": @"OPENAI API KEY",
        @"section_account_login": @"ACCOUNT & LOGIN SETTINGS",
        @"account_login_menu_row": @"Sign In & Account (ChatGPT / API Key)",
        @"models_screen_title": @"ChatGPT Models",
        @"section_language": @"LANGUAGE",
        @"section_system": @"SYSTEM INFO",
        @"language_label": @"App Language",
        @"siwc_login_btn": @"Continue with ChatGPT (Safari/QR)",
        @"siwc_manual_btn": @"Paste Verification URL Manually",
        @"siwc_connected": @"Connected",
        @"siwc_status": @"Status",
        @"siwc_enabled": @"ChatGPT plan usage is enabled",
        @"siwc_identity_only": @"Identity only",
        @"siwc_manage": @"Manage Usage (chatgpt.com)",
        @"siwc_disconnect": @"Disconnect Account",
        @"fetch_models_btn": @"Fetch Live Models",
        @"fetching_models": @"Fetching models...",
        @"lang_auto": @"Automatic (Device Language)",
        @"lang_tr": @"Türkçe",
        @"lang_en": @"English",
        @"instructions_placeholder": @"Tell ChatGPT what you want it to remember about you...",
        @"instructions_footer": @"Active (checked) system instructions are automatically applied to all chats. You can add, edit, or uncheck them.",
        @"add_prompt_button": @"+ Add New Instruction",
        @"add_prompt_title": @"New System Instruction",
        @"edit_prompt_title": @"Edit Instruction",
        @"prompt_delete_confirm_title": @"Delete Instruction",
        @"prompt_delete_confirm_msg": @"This custom instruction will be deleted. Are you sure?",
        @"prompt_title_placeholder": @"Title",
        @"prompt_content_placeholder": @"Body",
        @"welcome_msg": @"Welcome to ChatGPT Retro!\n\nAdapted for iOS 8+ iDevices to chat directly with OpenAI models.\n\nAccess past chats from the 'Chats' menu on the left, or open Settings via the gear icon on the right.",
        @"auth_prompt_title": @"Authentication Required",
        @"auth_prompt_msg": @"Please sign in with your ChatGPT account or enter an OpenAI API key in Settings to continue.",
        @"auth_prompt_login": @"Sign In with ChatGPT",
        @"wifi_scan": @"Copy the return URL on your phone, then scan this second QR code.",
        @"wifi_help": @"Use trusted Wi-Fi only. Paste the return link on the local page to send it to iPad automatically over HTTP.",
        @"wifi_missing": @"Connect to a private Wi-Fi network and reopen sign-in.",
        @"jwks_error": @"Unable to retrieve OpenAI signing keys.",
        @"identity_error": @"OpenAI ID token signature, expiry or claims could not be verified.",
        @"exchange_error": @"Code exchange failed. Try again with a new QR code.",
        @"callback_error": @"Missing or mismatched code or client ID in the return link. Restart sign-in.",
        @"switch_account": @"Choose Account or Workspace",
        @"new_workspace": @"New Account or Workspace",
        @"enable_plan": @"Enable Plan Usage",
        @"invalid_callback": @"Invalid or expired link. Paste the full URL for the latest QR code or reopen sign-in.",
        @"plan_missing": @"Enable plan usage in account settings or disconnect and use your API key.",
        @"workspace_error": @"Unable to verify the account. Restart sign-in. To switch workspaces, choose New Account or Workspace.",
        @"plan_ineligible": @"Plan usage is unavailable for this account or workspace. Choose another workspace.",
        @"plan_unavailable": @"Workspace details are temporarily unavailable. Try again later.",
        @"incomplete": @"The response did not finish. Try again.",
        @"storage_error": @"Could not save the session to Keychain. Check device lock and app signing.",
        @"limit_error": @"Usage limit reached. Open Manage Usage in account settings.",
        @"auth_prompt_settings": @"Open Settings",
        @"auth_status_ready": @" [Ready]",
        @"auth_status_need_login": @" [Login Required]",
        @"auth_status_plan": @" [ChatGPT Plan]",
        @"qr_step1_desc": @"1. Scan this QR code with your iPhone or modern device camera to sign in:",
        @"qr_copy_link": @"Copy Sign In Link to Clipboard",
        @"qr_step2_desc": @"2. A connection error on the phone is expected. Copy the full 127.0.0.1 URL. Tap Wi-Fi above or paste it here.",
        @"qr_paste_btn": @"Paste from Clipboard and Complete",
        @"qr_safari_btn": @"Open Directly in iPad Safari",
        @"model_label": @"Model",
        @"apikey_label": @"API Key",
        @"host_id_label": @"Device ID",
        @"version_label": @"Version",
        @"section_capabilities": @"MODEL CAPABILITIES & TOOLS",
        @"cap_reasoning_effort": @"Reasoning Effort",
        @"cap_reasoning_summary": @"Reasoning Summary",
        @"cap_web_search": @"Live Web Search",
        @"cap_code_interpreter": @"Python Code Interpreter",
        @"cap_temperature": @"Creativity (Temperature)",
        @"effort_none": @"None",
        @"effort_minimal": @"Minimal",
        @"effort_low": @"Low",
        @"effort_medium": @"Medium",
        @"effort_high": @"High",
        @"effort_xhigh": @"xHigh",
        @"effort_max": @"Max",
        @"section_advanced": @"ADVANCED SETTINGS",
        @"adv_screen_title": @"Advanced Settings",
        @"adv_menu_row": @"Cost & Memory Optimizations",
        @"advanced_footer": @"These settings reduce input tokens on OpenAI API requests to significantly lower your bill.",
        @"adv_prompt_caching_title": @"Prompt Caching",
        @"adv_prompt_caching_desc": @"Caches system instructions and history to trigger OpenAI's 50%-80% discounted cache tariff.",
        @"adv_truncate_assistant_title": @"Truncate Assistant Responses",
        @"adv_truncate_assistant_desc": @"Trims middle portions of past long assistant messages to prevent redundant token transfer.",
        @"adv_token_counter_title": @"History Turns Limit",
        @"adv_token_counter_desc": @"Restricts how many prior turns are sent to the model. Lower values save significant token costs.",
        @"turns_count_format": @"Last %ld Turns",
        @"adv_keyword_filtering_title": @"Keyword Filtering",
        @"adv_keyword_filtering_desc": @"Picks past messages that share keywords with your new query, skipping unrelated turns."
    };
}

- (NSString *)stringForKey:(NSString *)key {
    BOOL tr = [self isTurkish];
    NSDictionary *target = tr ? self.trDict : self.enDict;
    NSString *val = target[key];
    if (val) return val;
    return self.enDict[key] ?: key;
}

@end
