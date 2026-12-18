package it.hamburgeria.app

import android.app.Application
import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build

/**
 * Crea i canali delle notifiche all'avvio del PROCESSO (come StaffApplication dell'app di
 * gestione), quindi anche quando è FCM a svegliare l'app in background: i canali esistono
 * prima che arrivi la prima push.
 *
 * Gli id devono coincidere con supabase/functions/_shared/push_templates.ts
 * (android.notification.channel_id): `orders` (ordini e "il rider è vicino"), `promotions`
 * (campagne promozionali), `info` (avvisi di servizio, anche canale predefinito di FCM).
 * Suono di sistema predefinito per tutti (nessun suono personalizzato).
 * Attenzione: dopo la creazione Android non permette di cambiare suono o importanza di un
 * canale; per cambiarli serve un NUOVO id (e aggiornare push_templates.ts).
 */
class CustomerApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        createChannels()
    }

    private fun createChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return // canali da Android 8
        val manager = getSystemService(NotificationManager::class.java) ?: return
        val channels = listOf(
            NotificationChannel(ORDERS, "Ordini", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "Stato dei tuoi ordini e arrivo del rider"
                enableVibration(true)
            },
            NotificationChannel(PROMOTIONS, "Promozioni", NotificationManager.IMPORTANCE_DEFAULT).apply {
                description = "Offerte e promozioni del locale (solo se le hai accettate)"
            },
            NotificationChannel(INFO, "Avvisi del locale", NotificationManager.IMPORTANCE_DEFAULT).apply {
                description = "Comunicazioni di servizio, per esempio giorni di chiusura"
            },
        )
        // Idempotente: se un canale esiste già Android aggiorna solo nome e descrizione.
        manager.createNotificationChannels(channels)
    }

    companion object {
        const val ORDERS = "orders"
        const val PROMOTIONS = "promotions"
        const val INFO = "info"
    }
}
