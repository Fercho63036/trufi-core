import '../models/data_snapshot.dart';
import '../models/mailbox_v2.dart';

abstract interface class TrufiBolMailboxRepository {
  Future<DataSnapshot<MailboxTypes>> getMailboxTypes();
  Future<MailboxReceipt> submitMailbox(MailboxReport report);
  Future<MailboxTicket> getMailboxTicket(String ticket);
}
