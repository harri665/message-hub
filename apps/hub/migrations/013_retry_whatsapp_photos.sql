-- Old WhatsApp photos were given up on once WhatsApp's servers no longer had them. They can now be fetched from the
-- phone, so describe them after all. Stickers and unsupported formats are simply skipped again, at no cost.
update attachment a
set description_state = null, description_tries = 0
from message m join conversation c on c.id = m.conversation_id
where m.id = a.message_id and c.network = 'whatsapp' and a.mime like 'image/%'
  and a.description_state in ('skipped', 'error') and a.storage_path is null;
