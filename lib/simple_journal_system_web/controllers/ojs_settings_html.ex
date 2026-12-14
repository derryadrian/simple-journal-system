defmodule SimpleJournalSystemWeb.OjsSettingsHTML do
  @moduledoc """
  Template halaman pengaturan jurnal (tab Journal dan Workflow).
  """

  use SimpleJournalSystemWeb, :html

  embed_templates "ojs_settings_html/*"

  @tabs [{"journal", "Journal"}, {"workflow", "Workflow"}]
  @journal_fields ~w(name acronym description publisherInstitution contactName contactEmail onlineIssn printIssn)
  @workflow_fields ~w(reviewGuidelines)

  def tabs, do: @tabs

  @doc "Kolom yang tampil di tab ini."
  def tab_fields("workflow"), do: @workflow_fields
  def tab_fields(_tab), do: @journal_fields

  @doc "Kolom tab lain: dikirim tersembunyi agar nilainya tidak ikut terhapus saat menyimpan."
  def other_fields("workflow"), do: @journal_fields
  def other_fields(_tab), do: @workflow_fields

  @labels %{
    "name" => "Journal name",
    "acronym" => "Acronym",
    "description" => "Description",
    "publisherInstitution" => "Publisher",
    "contactName" => "Principal contact name",
    "contactEmail" => "Principal contact email",
    "onlineIssn" => "Online ISSN",
    "printIssn" => "Print ISSN",
    "reviewGuidelines" => "Review guidelines"
  }

  def label(name), do: Map.fetch!(@labels, name)

  def textarea?(name), do: name in ["description", "reviewGuidelines"]
end
